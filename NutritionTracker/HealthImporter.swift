import Foundation
import SwiftData
import Combine

/// Fills the well-being store from Apple Health. It only ever writes to the container
/// it was built with, and never deletes.
@MainActor
final class HealthImporter: ObservableObject {
    private enum Key {
        static let connected = "health.connected"
        static let lastImport = "health.lastImport"
        static let foundTypes = "health.foundTypes"
        static let nothingFound = "health.lastFoundNothing"
        static let preferredSleepSource = "health.preferredSleepSource"
        static let sleepSources = "health.seenSleepSources"
    }

    /// How far back the first import goes, and the furthest any import goes.
    private static let historyDays = 30
    /// Later imports look this far back before the last one, to catch late syncs.
    private static let lookbackDays = 7

    private let source: any HealthDataSource
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    private var running: Task<Void, Never>?
    private var runAgain = false

    @Published private(set) var isConnected: Bool
    @Published private(set) var lastImport: Date?
    @Published private(set) var lastError: String?
    /// The last import returned no samples at all, which is also what denied access looks like.
    @Published private(set) var nothingFound: Bool
    @Published private(set) var isImporting = false
    /// Goes up after every import, so screens know to reload.
    @Published private(set) var completedImports = 0
    /// Bundle identifier of the preferred sleep source; nil picks the most detailed one.
    @Published private(set) var preferredSleepSource: String?
    /// Sleep sources seen so far: bundle identifier to name.
    @Published private(set) var sleepSources: [String: String]

    init(source: any HealthDataSource, container: ModelContainer, defaults: UserDefaults = .standard,
         calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.source = source
        self.container = container
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        isConnected = defaults.bool(forKey: Key.connected)
        lastImport = defaults.object(forKey: Key.lastImport) as? Date
        nothingFound = defaults.bool(forKey: Key.nothingFound)
        preferredSleepSource = defaults.string(forKey: Key.preferredSleepSource)
        sleepSources = defaults.dictionary(forKey: Key.sleepSources) as? [String: String] ?? [:]
    }

    var isAvailable: Bool { source.isAvailable }

    var showsNothingFound: Bool { isAvailable && isConnected && nothingFound }

    /// Asks for read access (a no-op once answered), then imports. The only place that asks.
    func connect() async {
        guard isAvailable else { return }
        do {
            try await source.requestReadAccess()
        } catch {
            lastError = "Could not connect to Apple Health: \(error.localizedDescription)"
            return
        }
        isConnected = true
        defaults.set(true, forKey: Key.connected)
        await importNow()
    }

    func setPreferredSleepSource(_ id: String?) {
        preferredSleepSource = id
        defaults.set(id, forKey: Key.preferredSleepSource)
        // A run in progress has already read the old choice.
        if running != nil { runAgain = true }
    }

    /// Does nothing until connected. A call during an import waits for that one.
    func importNow() async {
        guard isAvailable, isConnected else { return }
        if let running {
            await running.value
            return
        }
        let task = Task {
            isImporting = true
            repeat {
                runAgain = false
                await runOnce()
            } while runAgain
            isImporting = false
            running = nil
        }
        running = task
        await task.value
    }

    private func runOnce() async {
        let time = now()
        let today = calendar.startOfDay(for: time)
        let found = Set(defaults.stringArray(forKey: Key.foundTypes) ?? [])
        var firstDays: [HealthEntryType: Date] = [:]
        for type in HealthEntryType.allCases {
            firstDays[type] = firstDay(today: today, time: time, found: found.contains(type.rawValue))
        }
        let firstDay = firstDays.values.min()!
        do {
            // One day earlier, so that a night starting the evening before is whole.
            let samples = try await source.samples(from: day(firstDay, adding: -1), to: time, calendar: calendar)
            // No suspension from here on: nothing may change between reading and writing.
            remember(samples.sleep)
            let types = try write(samples, firstDays: firstDays, today: today)
            lastImport = time
            lastError = nil
            nothingFound = samples.isEmpty
            defaults.set(time, forKey: Key.lastImport)
            defaults.set(samples.isEmpty, forKey: Key.nothingFound)
            defaults.set(found.union(types.map(\.rawValue)).sorted(), forKey: Key.foundTypes)
        } catch {
            lastError = "Could not import from Apple Health: \(error.localizedDescription)"
        }
        // Also after an error: some rows may have been saved.
        completedImports += 1
    }

    private func day(_ day: Date, adding days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: day)!
    }

    private func firstDay(today: Date, time: Date, found: Bool) -> Date {
        let earliest = day(today, adding: -Self.historyDays)
        // Each type on its own: until one has been found, access to it may only just
        // have been granted.
        guard found, let lastImport else { return earliest }
        let since = day(calendar.startOfDay(for: min(time, lastImport)), adding: -Self.lookbackDays)
        return max(earliest, since)
    }

    private func remember(_ samples: [SleepSample]) {
        var seen = sleepSources
        for sample in samples {
            seen[sample.sourceID] = sample.sourceName
        }
        guard seen != sleepSources else { return }
        sleepSources = seen
        defaults.set(seen, forKey: Key.sleepSources)
    }

    /// Stores what falls inside each type's window, and returns the types found there.
    private func write(_ samples: HealthSamples, firstDays: [HealthEntryType: Date],
                       today: Date) throws -> Set<HealthEntryType> {
        let firstDay = firstDays.values.min()!
        let found = HealthMapping.candidates(from: samples, preferredSleepSource: preferredSleepSource,
                                             calendar: calendar)
            .filter { $0.day(in: calendar) >= firstDays[$0.type]! }
        let context = container.mainContext
        let store = WellbeingStore(context: context, calendar: calendar)
        let stored = try existing(in: context, from: day(firstDay, adding: -2))
        let resolved = HealthReconciler.resolve(found, existing: stored, calendar: calendar)
        let usualDays = Set(stored.filter { $0.manualNight == .usualTimes }.map(\.day))
        let yesterday = day(today, adding: -1)

        for candidate in resolved {
            let filed = candidate.day(in: calendar)
            // Replacing a logged night is the user's choice, however old it is.
            let replaces = HealthReconciler.isFullNight(candidate) && usualDays.contains(filed)
            let status: EntryStatus = filed >= yesterday || replaces ? .suggested : .confirmed
            let name = candidate.sourceName
            let id = candidate.externalID
            switch candidate.value {
            case let .sleep(asleepMinutes, _):
                try store.upsertSuggestion(SleepEntry(
                    start: candidate.start, end: candidate.end, asleepMinutes: asleepMinutes,
                    source: .appleHealth, sourceName: name, externalID: id), status: status)
            case let .workout(kind, minutes):
                try store.upsertSuggestion(ActivityEntry(
                    kind: kind, start: candidate.start, durationMinutes: minutes,
                    source: .appleHealth, sourceName: name, externalID: id), status: status)
            case let .daylight(minutes):
                try store.upsertSuggestion(SunlightEntry(
                    day: candidate.start, minutes: minutes,
                    source: .appleHealth, sourceName: name, externalID: id, calendar: calendar), status: status)
            case let .weight(kg):
                try store.upsertSuggestion(BodyMeasurement(
                    kind: .weight, timestamp: candidate.start, weightKg: kg,
                    source: .appleHealth, sourceName: name, externalID: id), status: status)
            case let .bloodPressure(systolic, diastolic):
                try store.upsertSuggestion(BodyMeasurement(
                    kind: .bloodPressure, timestamp: candidate.start, systolic: systolic, diastolic: diastolic,
                    source: .appleHealth, sourceName: name, externalID: id), status: status)
            }
        }
        return Set(found.map(\.type))
    }

    /// Stored entries of every status, manual ones included.
    private func existing(in context: ModelContext, from: Date) throws -> [ExistingEntry] {
        func row(_ entry: any WellbeingEntry, _ type: HealthEntryType,
                 _ start: Date, _ end: Date, _ day: Date) -> ExistingEntry {
            ExistingEntry(type: type, externalID: entry.externalID, start: start, end: end, day: day,
                          status: entry.status,
                          isImported: entry.source == .appleHealth && !entry.externalID.isEmpty)
        }
        var rows: [ExistingEntry] = []
        rows += try context.fetch(FetchDescriptor<SleepEntry>(predicate: #Predicate { $0.end >= from }))
            .map {
                var result = row($0, .sleep, $0.start, $0.end, $0.day(in: calendar))
                result.isRetimed = $0.isRetimed
                if $0.source == .manual && $0.status == .confirmed {
                    // A short sleep typed by hand may be a nap, so it holds no night.
                    if $0.isRetimed {
                        result.manualNight = .corrected
                    } else if $0.isUsualTimes {
                        result.manualNight = .usualTimes
                    } else if SleepRules.isFullNight($0) {
                        result.manualNight = .byHand
                    }
                }
                return result
            }
        rows += try context.fetch(FetchDescriptor<ActivityEntry>(predicate: #Predicate { $0.start >= from }))
            .map {
                row($0, .activity, $0.start, $0.start.addingTimeInterval(Double($0.durationMinutes) * 60),
                    calendar.startOfDay(for: $0.start))
            }
        rows += try context.fetch(FetchDescriptor<SunlightEntry>(predicate: #Predicate { $0.day >= from }))
            .map {
                row($0, .daylight, $0.day, $0.day, HealthMapping.sunlightDay(
                    externalID: $0.externalID, stored: $0.day, calendar: calendar))
            }
        rows += try context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.timestamp >= from }))
            .map {
                row($0, $0.kind == .weight ? .weight : .bloodPressure, $0.timestamp, $0.timestamp,
                    calendar.startOfDay(for: $0.timestamp))
            }
        return rows
    }
}
