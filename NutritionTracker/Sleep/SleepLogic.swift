import Foundation
import SwiftData

// All sleep rules, free of views. Quality is only ever the user's own rating.

/// Wall-clock bedtime and wake time, in minutes after midnight.
struct SleepClockTimes: Equatable {
    var bedMinute: Int
    var wakeMinute: Int

    /// Offered until there are enough confirmed nights.
    static let fallback = SleepClockTimes(bedMinute: 23 * 60, wakeMinute: 7 * 60)
}

enum SleepValidationError: Equatable {
    case endNotAfterStart, longerThan24Hours, qualityOutOfRange

    var message: String {
        switch self {
        case .endNotAfterStart: return "Wake time must be after bedtime."
        case .longerThan24Hours: return "A night can't be longer than 24 hours."
        case .qualityOutOfRange: return "Quality must be 1 to 5."
        }
    }
}

/// One calendar day of history; nil = missing, never zero.
struct SleepDay: Equatable {
    var day: Date
    var minutes: Int?
    var quality: Int?
}

struct SleepAverages: Equatable {
    /// Over the days with a night.
    var minutes: Double?
    /// Over the rated nights.
    var quality: Double?
    var nights: Int
}

enum SleepRules {
    private static let usualNightCount = 14
    private static let minimumNightsForUsual = 5

    // MARK: - Nights

    /// Imported naps are left out; a short night typed by hand is not.
    static func isNight(_ entry: SleepEntry) -> Bool {
        entry.asleepMinutes >= InsightDays.minimumMainSleep || entry.source == .manual
    }

    /// The confirmed night of each wake-up day, the longest one if there are several.
    static func nightsByWakeDay(_ entries: [SleepEntry], calendar: Calendar) -> [Date: SleepEntry] {
        longestByWakeDay(entries.filter { $0.status == .confirmed && isNight($0) }, calendar: calendar)
    }

    private static func longestByWakeDay(_ entries: [SleepEntry], calendar: Calendar) -> [Date: SleepEntry] {
        var nights: [Date: SleepEntry] = [:]
        for entry in entries {
            let day = entry.day(in: calendar)
            if let other = nights[day],
               (other.asleepMinutes, other.end) >= (entry.asleepMinutes, entry.end) { continue }
            nights[day] = entry
        }
        return nights
    }

    /// Long enough to be the night of its day and not a nap.
    static func isFullNight(_ entry: SleepEntry) -> Bool {
        entry.asleepMinutes >= InsightDays.minimumMainSleep
    }

    // MARK: - One night per day

    /// The one-tap night that confirming the imported `entry` would replace.
    static func usualNight(replacedBy entry: SleepEntry, among entries: [SleepEntry],
                           calendar: Calendar) -> SleepEntry? {
        guard entry.source == .appleHealth, entry.status == .suggested, isFullNight(entry) else { return nil }
        return entries.first {
            $0.isUsualTimes && $0.status == .confirmed && $0.day(in: calendar) == entry.day(in: calendar)
        }
    }

    /// Sleeps this close belong to one night, as in `HealthMapping`'s sessions.
    private static let sameNightGap: TimeInterval = 60 * 60

    /// The times overlap or nearly touch.
    static func isSameStretch(_ aStart: Date, _ aEnd: Date, _ bStart: Date, _ bEnd: Date) -> Bool {
        max(aStart, bStart).timeIntervalSince(min(aEnd, bEnd)) <= sameNightGap
    }

    /// Whether settling on `entry` leaves no place for `other`. Only imports and
    /// one-tap nights give way, and a separate sleep of the same date stays.
    private static func displaces(_ entry: SleepEntry, _ other: SleepEntry, calendar: Calendar) -> Bool {
        guard entry.persistentModelID != other.persistentModelID,
              isFullNight(entry) || entry.isRetimed,
              other.day(in: calendar) == entry.day(in: calendar),
              other.source == .appleHealth ? isFullNight(other) : other.isUsualTimes else { return false }
        // A corrected one-tap night is the night of its day, and an import chosen for
        // a one-tap day takes the guess's place, wherever the times fall.
        if entry.source == .manual && entry.isRetimed { return true }
        if entry.source == .appleHealth && other.isUsualTimes { return true }
        return isSameStretch(entry.start, entry.end, other.start, other.end)
    }

    /// The nights that give way when the user settles on `entry`.
    static func superseded(by entry: SleepEntry, among entries: [SleepEntry],
                           calendar: Calendar) -> [SleepEntry] {
        entries.filter { $0.status != .dismissed && displaces(entry, $0, calendar: calendar) }
    }

    /// Brings back what `retirer` had retired, unless another logged night also
    /// takes its place. Does not save; returns how to undo.
    static func release(retiredBy retirer: UUID, among entries: [SleepEntry],
                        calendar: Calendar) -> () -> Void {
        var undo: [() -> Void] = []
        for row in entries where row.retiredBy == retirer && row.status == .dismissed {
            let before = (status: row.statusRaw, by: row.retiredBy, was: row.retiredStatusRaw)
            undo.append {
                row.statusRaw = before.status
                row.retiredBy = before.by
                row.retiredStatusRaw = before.was
            }
            if let next = entries.first(where: {
                $0.id != retirer && $0.source == .manual && $0.status == .confirmed
                    && displaces($0, row, calendar: calendar)
            }) {
                row.retiredBy = next.id
            } else {
                row.statusRaw = row.retiredStatusRaw
                row.retiredBy = nil
                row.retiredStatusRaw = ""
            }
        }
        return { undo.forEach { $0() } }
    }

    /// The user's own rating and note move to the night that takes over.
    static func carryOver(from replaced: [SleepEntry], to entry: SleepEntry) {
        if entry.quality == nil { entry.quality = replaced.compactMap(\.quality).first }
        if entry.note.isEmpty { entry.note = replaced.map(\.note).first { !$0.isEmpty } ?? "" }
    }

    static func elapsedMinutes(start: Date, end: Date) -> Int {
        Int((end.timeIntervalSince(start) / 60).rounded())
    }

    // MARK: - Usual times

    /// The median of clock times on a circle: the circle is cut at its widest gap,
    /// so times either side of midnight stay together. `minutes` must not be empty.
    static func circularMedian(_ minutes: [Int]) -> Int {
        let sorted = minutes.sorted()
        var first = 0
        var widest = -1
        for index in sorted.indices {
            let next = index + 1 < sorted.count ? sorted[index + 1] : sorted[0] + 1440
            let gap = next - sorted[index]
            if gap > widest {
                widest = gap
                first = (index + 1) % sorted.count
            }
        }
        let rotated = sorted[first...] + sorted[..<first].map { $0 + 1440 }
        let values = Array(rotated)
        let middle = values.count / 2
        let median = values.count.isMultiple(of: 2)
            ? (values[middle - 1] + values[middle]) / 2
            : values[middle]
        return median % 1440
    }

    /// Median bedtime and wake time of the last 14 confirmed nights.
    static func usualTimes(from entries: [SleepEntry], calendar: Calendar) -> SleepClockTimes {
        // Short manual entries would skew the times, so only full nights count here.
        let full = entries.filter {
            $0.status == .confirmed && $0.asleepMinutes >= InsightDays.minimumMainSleep
        }
        let recent = longestByWakeDay(full, calendar: calendar)
            .sorted { $0.key > $1.key }
            .prefix(usualNightCount)
            .map(\.value)
        guard recent.count >= minimumNightsForUsual else { return .fallback }

        func minute(_ date: Date) -> Int {
            let clock = calendar.dateComponents([.hour, .minute], from: date)
            return clock.hour! * 60 + clock.minute!
        }
        return SleepClockTimes(bedMinute: circularMedian(recent.map { minute($0.start) }),
                               wakeMinute: circularMedian(recent.map { minute($0.end) }))
    }

    /// The night at these clock times that ends on `wakeDay`.
    static func interval(for times: SleepClockTimes, wakeDay: Date,
                         calendar: Calendar) -> (start: Date, end: Date) {
        func date(_ minute: Int, on day: Date) -> Date {
            calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)!
        }
        let day = calendar.startOfDay(for: wakeDay)
        let startDay = times.bedMinute < times.wakeMinute
            ? day
            : calendar.date(byAdding: .day, value: -1, to: day)!
        return (date(times.bedMinute, on: startDay), date(times.wakeMinute, on: day))
    }

    // MARK: - Editing

    static func validate(start: Date, end: Date, quality: Int?) -> SleepValidationError? {
        if end <= start { return .endNotAfterStart }
        if end.timeIntervalSince(start) > 86_400 { return .longerThan24Hours }
        if let quality, !(1...5).contains(quality) { return .qualityOutOfRange }
        return nil
    }

    /// The usual night as an entry that is NOT stored, for a day that has none yet.
    static func offer(_ day: Date, store: WellbeingStore, now: Date) throws -> (any WellbeingEntry)? {
        let own = try store.sleep(on: day)
        // A dismissed night counts too: it is not offered again.
        guard !own.contains(where: { $0.status == .suggested || isNight($0) }) else { return nil }

        let all = try store.context.fetch(FetchDescriptor<SleepEntry>())
        let times = usualTimes(from: all, calendar: store.calendar)
        let (start, end) = interval(for: times, wakeDay: day, calendar: store.calendar)
        guard end <= now else { return nil }
        let draft = SleepEntry(start: start, end: end,
                               asleepMinutes: elapsedMinutes(start: start, end: end))
        draft.isUsualTimes = true
        return draft
    }

    /// Stores the editor's values; validate them first. If saving fails nothing is
    /// left pending (no rollback: the context is shared with meals).
    static func save(editing existing: SleepEntry?, start: Date, end: Date, quality: Int?, note: String,
                     context: ModelContext, calendar: Calendar = .current,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let store = WellbeingStore(context: context, calendar: calendar)

        /// Dismisses the nights `entry` supersedes and saves; a failed save undoes that.
        func settle(_ entry: SleepEntry) throws {
            // Its times may have moved off a night it had retired.
            let restore = release(retiredBy: entry.id,
                                  among: try context.fetch(FetchDescriptor<SleepEntry>()),
                                  calendar: calendar)
            var others: [SleepEntry] = []
            var statuses: [String] = []
            do {
                others = superseded(by: entry, among: try store.sleep(on: entry.day(in: calendar)),
                                    calendar: calendar)
                statuses = others.map(\.statusRaw)
                carryOver(from: others, to: entry)
                for other in others {
                    // Choosing an import is final; a logged night can still be taken back.
                    if entry.source == .manual {
                        other.retiredBy = entry.id
                        other.retiredStatusRaw = other.statusRaw
                    }
                    other.status = .dismissed
                }
                try persist(context)
            } catch {
                for (other, raw) in zip(others, statuses) {
                    other.statusRaw = raw
                    other.retiredBy = nil
                    other.retiredStatusRaw = ""
                }
                restore()
                throw error
            }
        }

        guard let entry = existing else {
            let entry = SleepEntry(start: start, end: end,
                                   asleepMinutes: elapsedMinutes(start: start, end: end),
                                   quality: quality, note: note)
            context.insert(entry)
            do {
                try settle(entry)
            } catch {
                context.delete(entry)
                throw error
            }
            return
        }

        let previous = (start: entry.start, end: entry.end, asleep: entry.asleepMinutes,
                        quality: entry.quality, note: entry.note, status: entry.statusRaw,
                        usual: entry.isUsualTimes, retimed: entry.isRetimed)
        let sameStart = calendar.isDate(start, equalTo: entry.start, toGranularity: .minute)
        let sameEnd = calendar.isDate(end, equalTo: entry.end, toGranularity: .minute)
        let wasConfirmed = entry.status == .confirmed
        // Asked before the times change: was this the night, by one tap or by measurement?
        let wasNight = entry.isUsualTimes || (entry.source == .appleHealth && isFullNight(entry))
        if !sameStart { entry.start = start }
        if !sameEnd { entry.end = end }
        // An imported night keeps its measured asleep time unless its times change.
        if !sameStart || !sameEnd {
            entry.asleepMinutes = elapsedMinutes(start: entry.start, end: entry.end)
            entry.isUsualTimes = false
            if wasNight { entry.isRetimed = true }
        }
        entry.quality = quality
        entry.note = note
        entry.status = .confirmed
        do {
            // A rating or note on a stored night says nothing about which times are right.
            if wasConfirmed && sameStart && sameEnd {
                try persist(context)
            } else {
                try settle(entry)
            }
        } catch {
            entry.start = previous.start
            entry.end = previous.end
            entry.asleepMinutes = previous.asleep
            entry.quality = previous.quality
            entry.note = previous.note
            entry.statusRaw = previous.status
            entry.isUsualTimes = previous.usual
            entry.isRetimed = previous.retimed
            throw error
        }
    }

    // MARK: - Text

    static func cardText(_ entry: SleepEntry, replacing: Bool = false, locale: Locale = .current,
                         timeZone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        let start = entry.start.formatted(style)
        let end = entry.end.formatted(style)
        if replacing { return "Health has \(start) to \(end). Replace?" }
        if entry.sourceName.isEmpty && entry.source == .manual {
            return "Did you sleep \(start) to \(end)?"
        }
        let source = entry.sourceName.isEmpty ? "" : " (\(entry.sourceName))"
        return "Slept \(entry.asleepMinutes / 60)h \(entry.asleepMinutes % 60)m, \(start) to \(end)\(source)"
    }

    /// The logged times a replacement is compared with.
    static func loggedText(_ entry: SleepEntry, locale: Locale = .current,
                           timeZone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        return "You logged \(entry.start.formatted(style)) to \(entry.end.formatted(style))."
    }

    // MARK: - History

    /// Exactly `days` days, oldest first, ending on `today`.
    static func series(_ entries: [SleepEntry], days: Int, endingOn today: Date,
                       calendar: Calendar) -> [SleepDay] {
        let nights = nightsByWakeDay(entries, calendar: calendar)
        let last = calendar.startOfDay(for: today)
        return (0..<days).reversed().map { offset in
            let day = InsightDays.day(last, adding: -offset, calendar: calendar)
            return SleepDay(day: day, minutes: nights[day]?.asleepMinutes, quality: nights[day]?.quality)
        }
    }

    static func averages(_ days: [SleepDay]) -> SleepAverages {
        func mean(_ values: [Int]) -> Double? {
            values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
        }
        let minutes = days.compactMap(\.minutes)
        return SleepAverages(minutes: mean(minutes), quality: mean(days.compactMap(\.quality)),
                             nights: minutes.count)
    }

    /// One row per calendar week with a night in the last `days` days, newest first.
    /// A row averages its whole week up to today, not only the days in that window.
    static func weeklyAverages(_ entries: [SleepEntry], days: Int, endingOn today: Date,
                               calendar: Calendar) -> [(weekStart: Date, averages: SleepAverages)] {
        let last = calendar.startOfDay(for: today)
        let first = InsightDays.day(last, adding: 1 - days, calendar: calendar)
        let nights = nightsByWakeDay(entries, calendar: calendar).filter { $0.key <= last }

        func weekStart(_ day: Date) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: day)!.start
        }
        let shown = Set(nights.keys.filter { $0 >= first }.map(weekStart))
        return shown.sorted(by: >).map { week in
            let rows = nights.filter { weekStart($0.key) == week }.map {
                SleepDay(day: $0.key, minutes: $0.value.asleepMinutes, quality: $0.value.quality)
            }
            return (week, averages(rows))
        }
    }
}
