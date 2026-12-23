import Foundation
import SwiftData

// Well-being data (sleep, activity, sunlight, stress, body measurements).
// Kept in its own store, apart from meals, with no relationship to `Meal`.
// The models follow the CloudKit rules (defaults or optionals, no unique constraints).

// MARK: - Enums (stored as raw strings)

enum WellbeingSource: String {
    case manual, appleHealth
}

enum EntryStatus: String {
    case suggested, confirmed, dismissed
}

enum ActivityKind: String, CaseIterable {
    case walk, run, cycle, strength, swim, yoga, other
}

enum BodyMeasurementKind: String {
    case weight, bloodPressure
}

// MARK: - Day assignment

enum WellbeingDay {
    /// A sleep belongs to the day it ends on (the wake-up day).
    static func forSleep(end: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: end)
    }
}

// MARK: - Common behaviour

protocol WellbeingEntry: PersistentModel {
    var sourceRaw: String { get set }
    var sourceName: String { get set }
    /// HealthKit UUID or a stable derived key. Empty means no external identity.
    var externalID: String { get set }
    var statusRaw: String { get set }

    static func descriptor(externalID: String) -> FetchDescriptor<Self>
    /// Copies the measured values (not identity or status) from a re-imported entry.
    func updateValues(from other: Self)
}

extension WellbeingEntry {
    var source: WellbeingSource {
        get { WellbeingSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var status: EntryStatus {
        get { EntryStatus(rawValue: statusRaw) ?? .suggested }
        set { statusRaw = newValue.rawValue }
    }
}

// MARK: - Models

@Model
final class SleepEntry: WellbeingEntry {
    var id: UUID = UUID()
    var sourceRaw: String = WellbeingSource.manual.rawValue
    var sourceName: String = ""
    var externalID: String = ""
    var statusRaw: String = EntryStatus.confirmed.rawValue
    var start: Date = Date()
    var end: Date = Date()
    var asleepMinutes: Int = 0
    var quality: Int?  // 1-5
    var note: String = ""
    /// True for a night stored from the usual-times card and not retimed since; false
    /// for one entered by hand. Nil on nights saved before this was recorded.
    var fromUsualTimes: Bool?

    init(start: Date, end: Date, asleepMinutes: Int, quality: Int? = nil, note: String = "",
         source: WellbeingSource = .manual, sourceName: String = "", externalID: String = "",
         status: EntryStatus = .confirmed, fromUsualTimes: Bool = false) {
        self.fromUsualTimes = fromUsualTimes
        self.start = start
        self.end = end
        self.asleepMinutes = asleepMinutes
        self.quality = quality
        self.note = note
        self.sourceRaw = source.rawValue
        self.sourceName = sourceName
        self.externalID = externalID
        self.statusRaw = status.rawValue
    }

    func day(in calendar: Calendar = .current) -> Date {
        WellbeingDay.forSleep(end: end, calendar: calendar)
    }

    static func descriptor(externalID: String) -> FetchDescriptor<SleepEntry> {
        FetchDescriptor(predicate: #Predicate { $0.externalID == externalID })
    }

    func updateValues(from other: SleepEntry) {
        start = other.start
        end = other.end
        asleepMinutes = other.asleepMinutes
        quality = other.quality
        note = other.note
    }
}

@Model
final class ActivityEntry: WellbeingEntry {
    var id: UUID = UUID()
    var sourceRaw: String = WellbeingSource.manual.rawValue
    var sourceName: String = ""
    var externalID: String = ""
    var statusRaw: String = EntryStatus.confirmed.rawValue
    var kindRaw: String = ActivityKind.other.rawValue
    var start: Date = Date()
    var durationMinutes: Int = 0
    var intensity: Int?  // 1-3
    var note: String = ""

    var kind: ActivityKind {
        get { ActivityKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    init(kind: ActivityKind, start: Date, durationMinutes: Int, intensity: Int? = nil, note: String = "",
         source: WellbeingSource = .manual, sourceName: String = "", externalID: String = "",
         status: EntryStatus = .confirmed) {
        self.kindRaw = kind.rawValue
        self.start = start
        self.durationMinutes = durationMinutes
        self.intensity = intensity
        self.note = note
        self.sourceRaw = source.rawValue
        self.sourceName = sourceName
        self.externalID = externalID
        self.statusRaw = status.rawValue
    }

    static func descriptor(externalID: String) -> FetchDescriptor<ActivityEntry> {
        FetchDescriptor(predicate: #Predicate { $0.externalID == externalID })
    }

    func updateValues(from other: ActivityEntry) {
        kindRaw = other.kindRaw
        start = other.start
        durationMinutes = other.durationMinutes
        intensity = other.intensity
        note = other.note
    }
}

@Model
final class SunlightEntry: WellbeingEntry {
    var id: UUID = UUID()
    var sourceRaw: String = WellbeingSource.manual.rawValue
    var sourceName: String = ""
    var externalID: String = ""
    var statusRaw: String = EntryStatus.confirmed.rawValue
    var day: Date = Date()  // start of the day
    var minutes: Int = 0

    init(day: Date, minutes: Int,
         source: WellbeingSource = .manual, sourceName: String = "", externalID: String = "",
         status: EntryStatus = .confirmed, calendar: Calendar = .current) {
        self.day = calendar.startOfDay(for: day)
        self.minutes = minutes
        self.sourceRaw = source.rawValue
        self.sourceName = sourceName
        self.externalID = externalID
        self.statusRaw = status.rawValue
    }

    static func descriptor(externalID: String) -> FetchDescriptor<SunlightEntry> {
        FetchDescriptor(predicate: #Predicate { $0.externalID == externalID })
    }

    func updateValues(from other: SunlightEntry) {
        day = other.day
        minutes = other.minutes
    }
}

@Model
final class StressEntry: WellbeingEntry {
    var id: UUID = UUID()
    var sourceRaw: String = WellbeingSource.manual.rawValue
    var sourceName: String = ""
    var externalID: String = ""
    var statusRaw: String = EntryStatus.confirmed.rawValue
    var day: Date = Date()  // start of the day
    var level: Int = 3  // 1-5
    var note: String = ""
    var tagsRaw: String = ""  // comma-separated StressTag raw values
    /// When the level was last tapped on the card.
    var answeredAt: Date?
    /// What a suggestion from Apple Health rests on; empty for everything else.
    var evidence: String = ""

    var tags: [StressTag] {
        get { tagsRaw.split(separator: ",").compactMap { StressTag(rawValue: String($0)) } }
        set { tagsRaw = StressTag.allCases.filter(newValue.contains).map(\.rawValue).joined(separator: ",") }
    }

    init(day: Date, level: Int, note: String = "", evidence: String = "", tags: [StressTag] = [],
         source: WellbeingSource = .manual, sourceName: String = "", externalID: String = "",
         status: EntryStatus = .confirmed, calendar: Calendar = .current) {
        self.day = calendar.startOfDay(for: day)
        self.level = level
        self.note = note
        self.evidence = evidence
        self.tags = tags
        self.sourceRaw = source.rawValue
        self.sourceName = sourceName
        self.externalID = externalID
        self.statusRaw = status.rawValue
    }

    static func descriptor(externalID: String) -> FetchDescriptor<StressEntry> {
        FetchDescriptor(predicate: #Predicate { $0.externalID == externalID })
    }

    func updateValues(from other: StressEntry) {
        day = other.day
        level = other.level
        note = other.note
        tagsRaw = other.tagsRaw
        evidence = other.evidence
    }
}

@Model
final class BodyMeasurement: WellbeingEntry {
    var id: UUID = UUID()
    var sourceRaw: String = WellbeingSource.manual.rawValue
    var sourceName: String = ""
    var externalID: String = ""
    var statusRaw: String = EntryStatus.confirmed.rawValue
    var kindRaw: String = BodyMeasurementKind.weight.rawValue
    var timestamp: Date = Date()
    var weightKg: Double?
    var systolic: Int?
    var diastolic: Int?

    var kind: BodyMeasurementKind {
        get { BodyMeasurementKind(rawValue: kindRaw) ?? .weight }
        set { kindRaw = newValue.rawValue }
    }

    init(kind: BodyMeasurementKind, timestamp: Date, weightKg: Double? = nil,
         systolic: Int? = nil, diastolic: Int? = nil,
         source: WellbeingSource = .manual, sourceName: String = "", externalID: String = "",
         status: EntryStatus = .confirmed) {
        self.kindRaw = kind.rawValue
        self.timestamp = timestamp
        self.weightKg = weightKg
        self.systolic = systolic
        self.diastolic = diastolic
        self.sourceRaw = source.rawValue
        self.sourceName = sourceName
        self.externalID = externalID
        self.statusRaw = status.rawValue
    }

    static func descriptor(externalID: String) -> FetchDescriptor<BodyMeasurement> {
        FetchDescriptor(predicate: #Predicate { $0.externalID == externalID })
    }

    func updateValues(from other: BodyMeasurement) {
        kindRaw = other.kindRaw
        timestamp = other.timestamp
        weightKg = other.weightKg
        systolic = other.systolic
        diastolic = other.diastolic
    }
}

// MARK: - Store

enum UpsertResult: Equatable {
    case inserted, updated, skipped
}

/// Reads and writes well-being entries. Fetches return entries of every status,
/// dismissed ones included; callers filter for what they show.
struct WellbeingStore {
    let context: ModelContext
    var calendar: Calendar = .current

    /// Inserts the entry (or keeps it, if already stored) and saves.
    func save<E: WellbeingEntry>(_ entry: E) throws {
        context.insert(entry)
        try context.save()
    }

    /// Removes the row. A deleted import can be suggested again; to prevent that,
    /// set its status to `.dismissed` instead.
    func delete<E: WellbeingEntry>(_ entry: E) throws {
        context.delete(entry)
        try context.save()
    }

    /// Stores an imported entry, deduplicating on `externalID`. Only an entry that
    /// is still a suggestion is updated: confirmed and dismissed ones stay as they are.
    /// `status` applies to a new row only (older history arrives confirmed); an
    /// existing row never changes status.
    @discardableResult
    func upsertSuggestion<E: WellbeingEntry>(_ entry: E, status: EntryStatus = .suggested) throws -> UpsertResult {
        let existing = entry.externalID.isEmpty
            ? []
            : try context.fetch(E.descriptor(externalID: entry.externalID))

        if existing.isEmpty {
            entry.status = status
            try save(entry)
            return .inserted
        }
        // Sync or manual writes can leave several rows with one ID: any decided one wins.
        guard existing.allSatisfy({ $0.statusRaw == EntryStatus.suggested.rawValue }) else {
            return .skipped
        }
        for row in existing {
            row.updateValues(from: entry)
            row.sourceRaw = entry.sourceRaw
            row.sourceName = entry.sourceName
        }
        try context.save()
        return .updated
    }

    // MARK: Fetch by day

    /// Sleeps that ended on `day` (see `WellbeingDay.forSleep`).
    func sleep(on day: Date) throws -> [SleepEntry] {
        let (from, to) = bounds(of: day)
        return try context.fetch(FetchDescriptor<SleepEntry>(
            predicate: #Predicate { $0.end >= from && $0.end < to },
            sortBy: [SortDescriptor(\.end)]))
    }

    func activities(on day: Date) throws -> [ActivityEntry] {
        let (from, to) = bounds(of: day)
        return try context.fetch(FetchDescriptor<ActivityEntry>(
            predicate: #Predicate { $0.start >= from && $0.start < to },
            sortBy: [SortDescriptor(\.start)]))
    }

    func sunlight(on day: Date) throws -> [SunlightEntry] {
        let (from, to) = bounds(of: day)
        return try context.fetch(FetchDescriptor<SunlightEntry>(
            predicate: #Predicate { $0.day >= from && $0.day < to }))
    }

    func stress(on day: Date) throws -> [StressEntry] {
        let (from, to) = bounds(of: day)
        return try context.fetch(FetchDescriptor<StressEntry>(
            predicate: #Predicate { $0.day >= from && $0.day < to }))
    }

    func measurements(on day: Date) throws -> [BodyMeasurement] {
        let (from, to) = bounds(of: day)
        return try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.timestamp >= from && $0.timestamp < to },
            sortBy: [SortDescriptor(\.timestamp)]))
    }

    private func bounds(of day: Date) -> (Date, Date) {
        let start = calendar.startOfDay(for: day)
        return (start, calendar.date(byAdding: .day, value: 1, to: start)!)
    }
}

// MARK: - Container

enum WellbeingStoreConfig {
    /// Local only: App Store Review Guideline 5.1.3(ii) says apps may not store personal
    /// health information in iCloud. Turning sync on is the owner's decision.
    static let cloudKitDatabase: ModelConfiguration.CloudKitDatabase = .none
}

/// Builds the app's single container: the meals store and the separate "Wellbeing" store.
/// A nil URL means the default location.
enum WellbeingContainerFactory {
    static let mealModels: [any PersistentModel.Type] = [Meal.self, FoodItem.self, Drink.self]
    static let wellbeingModels: [any PersistentModel.Type] = [
        SleepEntry.self, ActivityEntry.self, SunlightEntry.self, StressEntry.self, BodyMeasurement.self
    ]

    /// Unnamed on purpose: that keeps existing users' `default.store`.
    static func mealsConfiguration(
        url: URL? = nil, inMemory: Bool = false,
        cloudKit: ModelConfiguration.CloudKitDatabase = .automatic
    ) -> ModelConfiguration {
        let schema = Schema(mealModels)
        if let url {
            return ModelConfiguration(schema: schema, url: url, cloudKitDatabase: cloudKit)
        }
        return ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: cloudKit)
    }

    static func wellbeingConfiguration(url: URL? = nil, inMemory: Bool = false) -> ModelConfiguration {
        let schema = Schema(wellbeingModels)
        let cloudKit = WellbeingStoreConfig.cloudKitDatabase
        if let url {
            return ModelConfiguration("Wellbeing", schema: schema, url: url, cloudKitDatabase: cloudKit)
        }
        return ModelConfiguration("Wellbeing", schema: schema, isStoredInMemoryOnly: inMemory,
                                  cloudKitDatabase: cloudKit)
    }

    static func make(
        mealsURL: URL? = nil, wellbeingURL: URL? = nil, inMemory: Bool = false,
        mealsCloudKit: ModelConfiguration.CloudKitDatabase = .automatic
    ) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(mealModels + wellbeingModels),
            configurations: [
                mealsConfiguration(url: mealsURL, inMemory: inMemory,
                                   cloudKit: inMemory ? .none : mealsCloudKit),
                wellbeingConfiguration(url: wellbeingURL, inMemory: inMemory)
            ]
        )
    }
}
