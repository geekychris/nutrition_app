import Foundation
import SwiftData

// All sunlight rules, free of views. A day has one value; no row means not logged,
// which is not the same as a stored 0 ("none").

/// What the chips offer, as stored minutes.
enum SunlightChoice: Int, CaseIterable, Identifiable {
    case none = 0, about15 = 15, about30 = 30, hourOrMore = 60

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .about15: return "About 15 min"
        case .about30: return "About 30 min"
        case .hourOrMore: return "1 hour or more"
        }
    }
}

/// One calendar day of history; nil = missing, never zero.
struct SunlightDay: Equatable {
    var day: Date
    var minutes: Int?
    /// Chosen by the user rather than measured.
    var isManual = false
}

enum SunlightRules {
    /// Every row of `day`, of any status, also ones saved in another time zone.
    static func rows(on day: Date, store: WellbeingStore) throws -> [SunlightEntry] {
        let calendar = store.calendar
        let start = calendar.startOfDay(for: day)
        let from = start.addingTimeInterval(-36 * 3600)
        let to = start.addingTimeInterval(60 * 3600)
        return try store.context.fetch(FetchDescriptor<SunlightEntry>(
            predicate: #Predicate { $0.day >= from && $0.day <= to }))
            .filter { dayOf($0, calendar: calendar) == start }
    }

    private static func dayOf(_ entry: SunlightEntry, calendar: Calendar) -> Date {
        HealthMapping.sunlightDay(externalID: entry.externalID, stored: entry.day, calendar: calendar)
    }

    /// The row that stands for its day: confirmed before suggested, then typed before
    /// imported, then the larger. Dismissed rows never do.
    static func value(of rows: [SunlightEntry]) -> SunlightEntry? {
        func rank(_ entry: SunlightEntry) -> (Int, Int, Int) {
            (entry.status == .confirmed ? 1 : 0, entry.source == .manual ? 1 : 0, entry.minutes)
        }
        return rows.filter { $0.status != .dismissed }.max { rank($0) < rank($1) }
    }

    /// The only way a value is written. The day's row is changed rather than a second
    /// one added. It keeps its `externalID`, so that with it now confirmed an import
    /// neither overwrites it nor adds another. Other rows are dismissed, not deleted.
    static func set(_ minutes: Int, day: Date, context: ModelContext, calendar: Calendar = .current,
                    persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let rows = try rows(on: day, store: WellbeingStore(context: context, calendar: calendar))
        guard let target = value(of: rows) ?? rows.first else {
            let entry = SunlightEntry(day: day, minutes: minutes, calendar: calendar)
            context.insert(entry)
            do {
                try persist(context)
            } catch {
                context.delete(entry)
                throw error
            }
            return
        }

        let others = rows.filter { $0 !== target }
        let unchanged = target.minutes == minutes && target.source == .manual
            && target.sourceName.isEmpty && target.status == .confirmed
            && others.allSatisfy { $0.status == .dismissed }
        guard !unchanged else { return }

        let previous = (minutes: target.minutes, source: target.sourceRaw, name: target.sourceName)
        let statuses = rows.map(\.statusRaw)
        target.minutes = minutes
        target.source = .manual
        target.sourceName = ""
        target.status = .confirmed
        for other in others {
            other.status = .dismissed
        }
        do {
            try persist(context)
        } catch {
            // No rollback: the context is shared with meals
            target.minutes = previous.minutes
            target.sourceRaw = previous.source
            target.sourceName = previous.name
            for (row, status) in zip(rows, statuses) {
                row.statusRaw = status
            }
            throw error
        }
    }

    // MARK: - Text

    static func text(minutes: Int, isManual: Bool) -> String {
        if minutes == 0 { return SunlightChoice.none.label }
        if isManual, let choice = SunlightChoice(rawValue: minutes) { return choice.label }
        return "\(minutes) min"
    }

    // MARK: - History

    /// Exactly `days` days, oldest first, ending on `today`.
    static func series(_ entries: [SunlightEntry], days: Int, endingOn today: Date,
                       calendar: Calendar) -> [SunlightDay] {
        let byDay = Dictionary(grouping: entries.filter { $0.status == .confirmed }) {
            dayOf($0, calendar: calendar)
        }
        let last = calendar.startOfDay(for: today)
        return (0..<days).reversed().map { offset in
            let day = InsightDays.day(last, adding: -offset, calendar: calendar)
            let shown = byDay[day].flatMap(value)
            return SunlightDay(day: day, minutes: shown?.minutes, isManual: shown?.source == .manual)
        }
    }

    /// Over the recorded days only; nil when there are none.
    static func average(_ series: [SunlightDay]) -> Double? {
        let minutes = series.compactMap(\.minutes)
        return minutes.isEmpty ? nil : Double(minutes.reduce(0, +)) / Double(minutes.count)
    }
}
