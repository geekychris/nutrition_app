import Foundation
import SwiftData

// All activity rules, free of views.

/// An activity the user does often, with how long it usually takes.
struct UsualActivity: Equatable, Identifiable {
    var kind: ActivityKind
    var minutes: Int

    var id: String { kind.rawValue }
    var title: String { "\(kind.rawValue.capitalized) \(minutes) min" }
}

enum ActivityValidationError: Equatable {
    case invalidDuration, intensityOutOfRange, startInFuture

    var message: String {
        switch self {
        case .invalidDuration: return "Duration must be 1 to 1440 minutes."
        case .intensityOutOfRange: return "Intensity must be 1 to 3."
        case .startInFuture: return "Start can't be in the future."
        }
    }
}

struct ActivityKindMinutes: Equatable {
    var kind: ActivityKind
    var minutes: Int
}

/// The confirmed active minutes of one calendar week.
struct ActivityWeek: Equatable {
    var weekStart: Date
    var total: Int
    var byKind: [ActivityKindMinutes]
}

enum ActivityRules {
    private static let historyDays = 90
    private static let durationCount = 10
    private static let chipCount = 3

    // MARK: - Most used

    /// Confirmed activities of the last 90 days, by kind, newest first.
    private static func history(_ entries: [ActivityEntry], now: Date,
                                calendar: Calendar) -> [ActivityKind: [ActivityEntry]] {
        let first = calendar.date(byAdding: .day, value: -historyDays, to: calendar.startOfDay(for: now))!
        let own = entries.filter {
            $0.status == .confirmed && $0.durationMinutes > 0 && $0.start >= first && $0.start <= now
        }
        return Dictionary(grouping: own, by: \.kind).mapValues { $0.sorted { $0.start > $1.start } }
    }

    /// Up to three kinds, the most frequent first, the more recent on a tie.
    static func usual(from entries: [ActivityEntry], now: Date, calendar: Calendar) -> [UsualActivity] {
        let byKind = history(entries, now: now, calendar: calendar)
        // In the order of `allCases`, and `sorted` is stable: equal starts stay in that order.
        let kinds = ActivityKind.allCases.filter { byKind[$0] != nil }.sorted {
            (byKind[$0]!.count, byKind[$0]![0].start) > (byKind[$1]!.count, byKind[$1]![0].start)
        }
        return kinds.prefix(chipCount).map { kind in
            UsualActivity(kind: kind, minutes: median(byKind[kind]!.prefix(durationCount).map(\.durationMinutes)))
        }
    }

    /// `values` must not be empty.
    private static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle] + 1) / 2
            : sorted[middle]
        return max(1, median)
    }

    // MARK: - One tap

    /// Today an activity has just ended. On a past day it starts at the usual time of
    /// that kind, or noon, so that a later import of it overlaps.
    static func startTime(for kind: ActivityKind, minutes: Int, day: Date, history entries: [ActivityEntry],
                          now: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        if calendar.isDate(day, inSameDayAs: now) {
            return max(start, now.addingTimeInterval(-Double(minutes) * 60))
        }
        let own = history(entries, now: now, calendar: calendar)[kind] ?? []
        let clockMinutes = own.prefix(durationCount).map { entry in
            let clock = calendar.dateComponents([.hour, .minute], from: entry.start)
            return clock.hour! * 60 + clock.minute!
        }
        let minute = clockMinutes.isEmpty ? 12 * 60 : SleepRules.circularMedian(clockMinutes)
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: start)!
    }

    /// Logs a usual activity. A matching import still waiting as a suggestion is
    /// confirmed instead, so the activity is not counted twice. `start` is a time the
    /// user gave; without one `startTime` picks it.
    static func log(_ usual: UsualActivity, day: Date, start: Date? = nil, context: ModelContext, now: Date,
                    calendar: Calendar, persist: (ModelContext) throws -> Void) throws {
        let entries = try context.fetch(FetchDescriptor<ActivityEntry>())
        let start = start ?? startTime(for: usual.kind, minutes: usual.minutes, day: day,
                                       history: entries, now: now, calendar: calendar)
        let length = Double(usual.minutes) * 60
        let end = start.addingTimeInterval(length)

        func shared(_ entry: ActivityEntry) -> TimeInterval {
            let other = entry.start.addingTimeInterval(Double(entry.durationMinutes) * 60)
            return min(end, other).timeIntervalSince(max(start, entry.start))
        }
        let match = entries
            .filter { entry in
                let shorter = min(length, Double(entry.durationMinutes) * 60)
                return entry.status == .suggested && entry.kind == usual.kind
                    && shared(entry) > 0 && shared(entry) >= shorter / 2
            }
            .max { shared($0) < shared($1) }

        if let match {
            let previous = match.statusRaw
            match.status = .confirmed
            do {
                try persist(context)
            } catch {
                // No rollback: the context is shared with meals
                match.statusRaw = previous
                throw error
            }
        } else {
            try insert(ActivityEntry(kind: usual.kind, start: start, durationMinutes: usual.minutes),
                       context: context, persist: persist)
        }
    }

    static func dayCard(_ day: Date, store: WellbeingStore, now: Date) throws -> WellbeingDayCard {
        let entries = try store.context.fetch(FetchDescriptor<ActivityEntry>())
        return .usualActivities(usual(from: entries, now: now, calendar: store.calendar))
    }

    // MARK: - Editing

    static func minutes(from text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces))
    }

    static func validate(start: Date, durationText: String, intensity: Int?,
                         now: Date) -> ActivityValidationError? {
        guard let minutes = minutes(from: durationText), (1...1440).contains(minutes) else {
            return .invalidDuration
        }
        if let intensity, !(1...3).contains(intensity) { return .intensityOutOfRange }
        if start > now { return .startInFuture }
        return nil
    }

    /// Stores the editor's values; validate them first. If saving fails nothing is
    /// left pending (no rollback: the context is shared with meals).
    static func save(editing existing: ActivityEntry?, kind: ActivityKind, start: Date, minutes: Int,
                     intensity: Int?, note: String, context: ModelContext, calendar: Calendar = .current,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let entry = existing else {
            try insert(ActivityEntry(kind: kind, start: start, durationMinutes: minutes,
                                     intensity: intensity, note: note),
                       context: context, persist: persist)
            return
        }

        let previous = (kind: entry.kindRaw, start: entry.start, minutes: entry.durationMinutes,
                        intensity: entry.intensity, note: entry.note, status: entry.statusRaw)
        entry.kind = kind
        // Imports are not on whole minutes: an untouched start stays as measured.
        if !calendar.isDate(start, equalTo: entry.start, toGranularity: .minute) { entry.start = start }
        entry.durationMinutes = minutes
        entry.intensity = intensity
        entry.note = note
        entry.status = .confirmed
        do {
            try persist(context)
        } catch {
            entry.kindRaw = previous.kind
            entry.start = previous.start
            entry.durationMinutes = previous.minutes
            entry.intensity = previous.intensity
            entry.note = previous.note
            entry.statusRaw = previous.status
            throw error
        }
    }

    private static func insert(_ entry: ActivityEntry, context: ModelContext,
                               persist: (ModelContext) throws -> Void) throws {
        context.insert(entry)
        do {
            try persist(context)
        } catch {
            context.delete(entry)
            throw error
        }
    }

    // MARK: - History

    /// One row per calendar week with an activity, among the last `weeks` weeks, newest first.
    static func weeklyTotals(_ entries: [ActivityEntry], weeks: Int = 8, endingOn today: Date,
                             calendar: Calendar) -> [ActivityWeek] {
        func weekStart(_ date: Date) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: date)!.start
        }
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today))!
        let first = calendar.date(byAdding: .weekOfYear, value: 1 - weeks, to: weekStart(today))!
        let own = entries.filter { $0.status == .confirmed && $0.start >= first && $0.start < end }

        return Dictionary(grouping: own) { weekStart($0.start) }
            .sorted { $0.key > $1.key }
            .map { week, rows in
                let byKind = ActivityKind.allCases.compactMap { kind -> ActivityKindMinutes? in
                    let ofKind = rows.filter { $0.kind == kind }
                    guard !ofKind.isEmpty else { return nil }
                    return ActivityKindMinutes(kind: kind,
                                               minutes: ofKind.reduce(0) { $0 + $1.durationMinutes })
                }
                return ActivityWeek(weekStart: week, total: byKind.reduce(0) { $0 + $1.minutes },
                                    byKind: byKind)
            }
    }
}
