import Foundation
import SwiftData

// All stress rules, free of views. A day has one level; no row means not recorded,
// which is not the same as calm.

/// What a stressful day can be about. The raw values are stored.
enum StressTag: String, CaseIterable, Identifiable {
    case work, family, health, money, travel, other

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// The day the card on Today asks about, with what is recorded for it.
struct StressPrompt: Equatable {
    var day: Date
    var isYesterday: Bool
    var level: Int? = nil
    var tags: [StressTag] = []
    var note = ""
    /// From a suggestion waiting for an answer; `level` is then nil.
    var suggestedLevel: Int? = nil
    var evidence = ""
}

/// One calendar day of history; nil level = missed.
struct StressDay: Equatable {
    var day: Date
    var level: Int?
    var tags: [StressTag] = []
}

enum StressRules {
    /// Today is asked about from this hour.
    static let eveningHour = 17
    /// Yesterday can be answered before this hour.
    static let lateAnswerHour = 12
    static let noteLimit = 200

    static func label(_ level: Int) -> String {
        switch level {
        case 1: return "Calm"
        case 2: return "Mostly calm"
        case 3: return "Somewhat stressful"
        case 4: return "Stressful"
        case 5: return "Very stressful"
        default: return "—"
        }
    }

    // MARK: - Reading

    /// The nearest midnight, so that a day saved in another time zone keeps its date.
    static func dayOf(_ entry: StressEntry, calendar: Calendar) -> Date {
        calendar.startOfDay(for: entry.day.addingTimeInterval(12 * 3600))
    }

    /// Every row of `day`, of any status.
    static func rows(on day: Date, store: WellbeingStore) throws -> [StressEntry] {
        let calendar = store.calendar
        let start = calendar.startOfDay(for: day)
        let from = start.addingTimeInterval(-36 * 3600)
        let to = start.addingTimeInterval(60 * 3600)
        return try store.context.fetch(FetchDescriptor<StressEntry>(
            predicate: #Predicate { $0.day >= from && $0.day <= to }))
            .filter { dayOf($0, calendar: calendar) == start }
    }

    /// The row that stands for its day: confirmed before suggested, then the last
    /// answered. Dismissed rows never do.
    static func value(of rows: [StressEntry]) -> StressEntry? {
        func rank(_ entry: StressEntry) -> (Int, Date) {
            (entry.status == .confirmed ? 1 : 0, entry.answeredAt ?? .distantPast)
        }
        return rows.filter { $0.status != .dismissed }.max { rank($0) < rank($1) }
    }

    // MARK: - The card

    /// Whether a tap on the card may still write `day`.
    static func canAnswer(_ day: Date, now: Date, calendar: Calendar) -> Bool {
        let today = calendar.startOfDay(for: now)
        let hour = calendar.component(.hour, from: now)
        let asked = calendar.startOfDay(for: day)
        if asked == today { return hour >= eveningHour }
        return asked == calendar.date(byAdding: .day, value: -1, to: today) && hour < lateAnswerHour
    }

    /// What the card asks while `shown` is on screen; nil for no card.
    static func prompt(_ shown: Date, store: WellbeingStore, now: Date) throws -> StressPrompt? {
        let calendar = store.calendar
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let hour = calendar.component(.hour, from: now)
        let shownDay = calendar.startOfDay(for: shown)

        func recorded(_ day: Date) throws -> StressEntry? {
            value(of: try rows(on: day, store: store)).flatMap { $0.status == .confirmed ? $0 : nil }
        }
        func prompt(_ day: Date, _ entry: StressEntry?) throws -> StressPrompt {
            var result = StressPrompt(day: day, isYesterday: day != today, level: entry?.level,
                                      tags: entry?.tags ?? [], note: entry?.note ?? "")
            if entry == nil, let suggested = value(of: try rows(on: day, store: store)),
               suggested.status == .suggested, suggested.source == .appleHealth {
                result.suggestedLevel = suggested.level
                result.evidence = suggested.evidence
            }
            return result
        }

        if shownDay == today, hour >= eveningHour {
            return try prompt(today, try recorded(today))
        }
        guard hour < lateAnswerHour, shownDay == today || shownDay == yesterday else { return nil }
        let entry = try recorded(yesterday)
        // Answered this morning: stays for tags, note and changes. Earlier: done.
        if let entry, !(entry.answeredAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false) {
            return nil
        }
        return try prompt(yesterday, entry)
    }

    static func dayCard(_ day: Date, store: WellbeingStore, now: Date) throws -> WellbeingDayCard {
        .stress(try prompt(day, store: store, now: now))
    }

    // MARK: - Writing

    /// One tap: a complete entry. Tags and note are kept.
    static func setLevel(_ level: Int, day: Date, now: Date, context: ModelContext,
                         calendar: Calendar = .current,
                         persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let level = min(max(level, 1), 5)
        let rows = try rows(on: day, store: WellbeingStore(context: context, calendar: calendar))
        if let current = value(of: rows), current.status == .confirmed, current.level == level,
           rows.allSatisfy({ $0 === current || $0.status == .dismissed }) {
            return
        }
        try upsert(rows, day: day, level: level, context: context, calendar: calendar, persist: persist) {
            $0.level = level
            $0.answeredAt = now
        }
    }

    /// Does nothing when the day has no confirmed entry.
    static func toggleTag(_ tag: StressTag, day: Date, context: ModelContext,
                          calendar: Calendar = .current,
                          persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let rows = try rows(on: day, store: WellbeingStore(context: context, calendar: calendar))
        guard let current = value(of: rows), current.status == .confirmed else { return }
        try upsert(rows, day: day, level: current.level, context: context, calendar: calendar,
                   persist: persist) {
            $0.tags = $0.tags.contains(tag) ? $0.tags.filter { $0 != tag } : $0.tags + [tag]
        }
    }

    /// For the editor, which sets everything at once.
    static func save(level: Int, tags: [StressTag], note: String, day: Date, context: ModelContext,
                     calendar: Calendar = .current,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let level = min(max(level, 1), 5)
        let note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(noteLimit))
        let rows = try rows(on: day, store: WellbeingStore(context: context, calendar: calendar))
        try upsert(rows, day: day, level: level, context: context, calendar: calendar, persist: persist) {
            $0.level = level
            $0.tags = tags
            $0.note = note
        }
    }

    /// Changes the day's row, or adds it. Other rows are dismissed, not deleted.
    private static func upsert(_ rows: [StressEntry], day: Date, level: Int, context: ModelContext,
                               calendar: Calendar, persist: (ModelContext) throws -> Void,
                               change: (StressEntry) -> Void) throws {
        guard let target = value(of: rows) ?? rows.first else {
            let entry = StressEntry(day: day, level: level, calendar: calendar)
            change(entry)
            context.insert(entry)
            do {
                try persist(context)
            } catch {
                context.delete(entry)
                throw error
            }
            return
        }

        let previous = (level: target.level, tags: target.tagsRaw, note: target.note,
                        answeredAt: target.answeredAt, source: target.sourceRaw, name: target.sourceName)
        let statuses = rows.map(\.statusRaw)
        change(target)
        target.source = .manual
        target.sourceName = ""
        target.status = .confirmed
        for other in rows where other !== target {
            other.status = .dismissed
        }
        do {
            try persist(context)
        } catch {
            // No rollback: the context is shared with meals
            target.level = previous.level
            target.tagsRaw = previous.tags
            target.note = previous.note
            target.answeredAt = previous.answeredAt
            target.sourceRaw = previous.source
            target.sourceName = previous.name
            for (row, status) in zip(rows, statuses) {
                row.statusRaw = status
            }
            throw error
        }
    }

    // MARK: - History

    /// Exactly `days` days, oldest first, ending on `today`.
    static func series(_ entries: [StressEntry], days: Int, endingOn today: Date,
                       calendar: Calendar) -> [StressDay] {
        let byDay = Dictionary(grouping: entries.filter { $0.status == .confirmed }) {
            dayOf($0, calendar: calendar)
        }
        let last = calendar.startOfDay(for: today)
        return (0..<days).reversed().map { offset in
            let day = InsightDays.day(last, adding: -offset, calendar: calendar)
            let shown = byDay[day].flatMap(value)
            return StressDay(day: day, level: shown?.level, tags: shown?.tags ?? [])
        }
    }

    /// Over the recorded days only; nil when there are none.
    static func average(_ series: [StressDay]) -> Double? {
        let levels = series.compactMap(\.level)
        return levels.isEmpty ? nil : Double(levels.reduce(0, +)) / Double(levels.count)
    }
}
