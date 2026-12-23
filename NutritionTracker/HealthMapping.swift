import Foundation

// Pure mapping from Apple Health samples to the entries the app stores.

enum HealthEntryType: String, CaseIterable {
    case sleep, activity, daylight, weight, bloodPressure, stress
}

/// One entry the import would like to store.
struct HealthCandidate: Equatable {
    enum Value: Equatable {
        case sleep(asleepMinutes: Int, isNap: Bool)
        case workout(kind: ActivityKind, minutes: Int)
        case daylight(minutes: Int)
        case weight(kg: Double)
        case bloodPressure(systolic: Int, diastolic: Int)
        case stress(level: Int, evidence: String)
    }

    var externalID: String
    var sourceName: String
    var start: Date
    var end: Date
    var value: Value
    /// Set by reconciling: a manual night of this day is stored, so the user is asked.
    var replacesManual = false

    var type: HealthEntryType {
        switch value {
        case .sleep: return .sleep
        case .workout: return .activity
        case .daylight: return .daylight
        case .weight: return .weight
        case .bloodPressure: return .bloodPressure
        case .stress: return .stress
        }
    }

    /// The day the entry is filed under.
    func day(in calendar: Calendar) -> Date {
        type == .sleep
            ? WellbeingDay.forSleep(end: end, calendar: calendar)
            : calendar.startOfDay(for: start)
    }
}

/// The share of the shorter span that two spans have in common is at least half.
private func mostlyOverlap(_ aStart: Date, _ aEnd: Date, _ bStart: Date, _ bEnd: Date) -> Bool {
    let shared = min(aEnd, bEnd).timeIntervalSince(max(aStart, bStart))
    let shorter = min(aEnd.timeIntervalSince(aStart), bEnd.timeIntervalSince(bStart))
    return shared > 0 && shared >= shorter / 2
}

/// Groups items that are connected, directly or through others, by `related`.
private func clusters<T>(_ items: [T], related: (T, T) -> Bool) -> [[T]] {
    var groups: [[T]] = []
    for item in items {
        var merged = [item]
        var others: [[T]] = []
        for group in groups {
            if group.contains(where: { related($0, item) }) {
                merged += group
            } else {
                others.append(group)
            }
        }
        groups = others + [merged]
    }
    return groups
}

enum HealthMapping {
    static func candidates(from samples: HealthSamples, preferredSleepSource: String?,
                           calendar: Calendar) -> [HealthCandidate] {
        sleep(samples.sleep, preferred: preferredSleepSource, calendar: calendar)
            + workouts(samples.workouts)
            + daylight(samples.daylight, calendar: calendar)
            + withoutRepeats(weights(samples.weights))
            + withoutRepeats(pressures(samples.pressures))
    }

    private static let daylightPrefix = "hk:daylight:"

    /// The day, in `calendar`, that a stored daylight total belongs to. It is stored as
    /// the midnight of the time zone it was saved in, which after travel falls inside
    /// another day. An imported row's ID keeps the date itself; other rows count for
    /// the nearest midnight.
    static func sunlightDay(externalID: String, stored: Date, calendar: Calendar) -> Date {
        dayInID(externalID, prefix: daylightPrefix, stored: stored, calendar: calendar)
    }

    private static let stressPrefix = "hk:stress:"

    /// Like `sunlightDay`, for a stored stress level.
    static func stressDay(externalID: String, stored: Date, calendar: Calendar) -> Date {
        dayInID(externalID, prefix: stressPrefix, stored: stored, calendar: calendar)
    }

    /// The one suggestion a day can have from Apple Health.
    static func stressCandidate(_ suggestion: StressSuggestion, day: Date,
                                calendar: Calendar) -> HealthCandidate {
        let start = calendar.startOfDay(for: day)
        return HealthCandidate(externalID: stressPrefix + dayKey(start, calendar),
                               sourceName: suggestion.sourceName,
                               start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!,
                               value: .stress(level: suggestion.level, evidence: suggestion.evidence))
    }

    private static func dayInID(_ externalID: String, prefix: String, stored: Date,
                                calendar: Calendar) -> Date {
        if externalID.hasPrefix(prefix) {
            let parts = externalID.dropFirst(prefix.count).prefix(10)
                .split(separator: "-").compactMap { Int($0) }
            // Midnights of one date are at most 26 hours apart between time zones. Further
            // off, the ID was written with another calendar.
            if parts.count == 3,
               let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
               abs(day.timeIntervalSince(stored)) <= 27 * 3600 {
                return day
            }
        }
        return calendar.startOfDay(for: stored.addingTimeInterval(12 * 3600))
    }

    // MARK: Sleep

    /// A stretch of sleep from one source.
    private struct Session {
        var sourceID: String
        var sourceName: String
        var start: Date
        var end: Date
        var asleep: TimeInterval
        var stages: Set<SleepStage>

        var midpoint: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

        func overlaps(_ other: Session) -> Bool { start < other.end && other.start < end }

        var isShort: Bool { asleep < 180 * 60 }

        /// The day this would count for as a night. Six hours on, an evening midpoint
        /// falls on the wake-up day.
        func nightDay(_ calendar: Calendar) -> Date {
            calendar.startOfDay(for: midpoint.addingTimeInterval(6 * 3600))
        }

        func isDaytimeNap(_ calendar: Calendar) -> Bool {
            isShort && (10..<20).contains(calendar.component(.hour, from: midpoint))
        }

        /// Short, and over before the day it would count for as a night.
        func isOverTheEveningBefore(_ calendar: Calendar) -> Bool {
            isShort && calendar.startOfDay(for: end) < nightDay(calendar)
        }
    }

    /// Awake gaps up to this long stay within one session.
    private static let sessionGap: TimeInterval = 60 * 60
    /// A short evening sleep followed this soon by night sleep is the start of that night.
    private static let bedtimeGap: TimeInterval = 2 * 60 * 60

    private static func sessions(_ samples: [SleepSample]) -> [Session] {
        var result: [Session] = []
        let asleep = samples.filter { $0.stage.isAsleep && $0.end > $0.start }
        for (sourceID, own) in Dictionary(grouping: asleep, by: \.sourceID) {
            var current: Session?
            for sample in own.sorted(by: { $0.start < $1.start }) {
                if var session = current, sample.start.timeIntervalSince(session.end) <= sessionGap {
                    // Count only the time not already covered by an earlier sample.
                    session.asleep += max(0, sample.end.timeIntervalSince(max(sample.start, session.end)))
                    session.end = max(session.end, sample.end)
                    session.stages.insert(sample.stage)
                    current = session
                } else {
                    if let current { result.append(current) }
                    current = Session(sourceID: sourceID, sourceName: sample.sourceName,
                                      start: sample.start, end: sample.end,
                                      asleep: sample.end.timeIntervalSince(sample.start),
                                      stages: [sample.stage])
                }
            }
            if let current { result.append(current) }
        }
        return result.filter { $0.asleep >= 60 }.sorted { ($0.start, $0.sourceID) < ($1.start, $1.sourceID) }
    }

    /// The sessions of exactly one source: sources are never added together.
    private static func oneSource(_ sessions: [Session], preferred: String?) -> [Session] {
        let bySource = Dictionary(grouping: sessions, by: \.sourceID)
        if let preferred, let own = bySource[preferred] { return own }
        func detail(_ own: [Session]) -> (Int, TimeInterval) {
            let stages = own.reduce(into: Set<SleepStage>()) { $0.formUnion($1.stages) }
            return (stages.intersection([.core, .deep, .rem]).count, own.reduce(0) { $0 + $1.asleep })
        }
        // Sorted by ID, and only a strictly better source replaces the first: ties are stable.
        var best: [Session] = []
        for id in bySource.keys.sorted() {
            let own = bySource[id]!
            if best.isEmpty || detail(own) > detail(best) { best = own }
        }
        return best
    }

    /// Separates night sleep from naps. An evening doze is a nap: counted as a night, it
    /// would take the next day's ID while being filed under today.
    private static func split(_ sessions: [Session], calendar: Calendar) -> (nights: [Session], naps: [Session]) {
        var nights: [Session] = []
        var naps: [Session] = []
        // Latest first, so that a night broken into several parts is followed backwards.
        for session in sessions.reversed() {
            let leadsIntoNight = nights.contains {
                $0.sourceID == session.sourceID && $0.nightDay(calendar) == session.nightDay(calendar)
                    && $0.start.timeIntervalSince(session.end) <= bedtimeGap
            }
            if session.isDaytimeNap(calendar) || (session.isOverTheEveningBefore(calendar) && !leadsIntoNight) {
                naps.insert(session, at: 0)
            } else {
                nights.insert(session, at: 0)
            }
        }
        return (nights, naps)
    }

    private static func sleep(_ samples: [SleepSample], preferred: String?,
                              calendar: Calendar) -> [HealthCandidate] {
        let (nightSessions, napSessions) = split(sessions(samples), calendar: calendar)
        let byDay = Dictionary(grouping: nightSessions) { $0.nightDay(calendar) }
        let nights = byDay.keys.sorted().map { day -> HealthCandidate in
            let own = oneSource(byDay[day]!, preferred: preferred)
            return candidate(own, id: "hk:sleep:night:\(dayKey(day, calendar))", isNap: false)
        }

        let napClusters = clusters(napSessions) { $0.overlaps($1) }
        let naps = napClusters
            .flatMap { oneSource($0, preferred: preferred) }
            .filter { nap in !nights.contains { nap.start < $0.end && $0.start < nap.end } }
            .sorted { $0.start < $1.start }
            .map { candidate([$0], id: "hk:sleep:nap:\(Int($0.start.timeIntervalSince1970))", isNap: true) }

        return nights + naps
    }

    private static func candidate(_ sessions: [Session], id: String, isNap: Bool) -> HealthCandidate {
        let asleep = sessions.reduce(0) { $0 + $1.asleep }
        return HealthCandidate(externalID: id, sourceName: sessions[0].sourceName,
                               start: sessions.map(\.start).min()!, end: sessions.map(\.end).max()!,
                               value: .sleep(asleepMinutes: Int((asleep / 60).rounded()), isNap: isNap))
    }

    private static func dayKey(_ day: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // MARK: Workouts

    private static func workouts(_ samples: [WorkoutSample]) -> [HealthCandidate] {
        let real = samples.filter { $0.durationSeconds >= 60 }.sorted { $0.start < $1.start }
        let groups = clusters(real) { mostlyOverlap($0.start, $0.end, $1.start, $1.end) }
        return groups.map { group in
            let longest = group.min {
                (-$0.durationSeconds, $0.sourceID, $0.uuid.uuidString)
                    < (-$1.durationSeconds, $1.sourceID, $1.uuid.uuidString)
            }!
            let minutes = Int((longest.durationSeconds / 60).rounded())
            // The end matches what the stored entry can express: start plus duration.
            return HealthCandidate(externalID: "hk:workout:\(longest.uuid.uuidString)",
                                   sourceName: longest.sourceName,
                                   start: longest.start,
                                   end: longest.start.addingTimeInterval(Double(minutes) * 60),
                                   value: .workout(kind: longest.kind, minutes: minutes))
        }.sorted { $0.start < $1.start }
    }

    // MARK: Daylight, weight, blood pressure

    private static func daylight(_ totals: [DaylightTotal], calendar: Calendar) -> [HealthCandidate] {
        totals.compactMap { total in
            let minutes = Int(total.minutes.rounded())
            guard minutes > 0 else { return nil }
            let day = calendar.startOfDay(for: total.day)
            return HealthCandidate(externalID: daylightPrefix + dayKey(day, calendar),
                                   sourceName: "Apple Health",
                                   start: day, end: calendar.date(byAdding: .day, value: 1, to: day)!,
                                   value: .daylight(minutes: minutes))
        }
    }

    private static func weights(_ samples: [WeightSample]) -> [HealthCandidate] {
        samples.map {
            HealthCandidate(externalID: "hk:weight:\($0.uuid.uuidString)", sourceName: $0.sourceName,
                            start: $0.date, end: $0.date, value: .weight(kg: $0.kg))
        }
    }

    /// One reading written to Health by two apps: the same value within a minute.
    private static func withoutRepeats(_ readings: [HealthCandidate]) -> [HealthCandidate] {
        var kept: [HealthCandidate] = []
        for reading in readings.sorted(by: { ($0.start, $0.externalID) < ($1.start, $1.externalID) }) {
            let isRepeat = kept.contains {
                $0.value == reading.value && reading.start.timeIntervalSince($0.start) <= 60
            }
            if !isRepeat { kept.append(reading) }
        }
        return kept
    }

    /// Pairs the two halves of a reading by source and time; a lone half is dropped.
    private static func pressures(_ samples: [PressureSample]) -> [HealthCandidate] {
        struct Key: Hashable {
            let sourceID: String
            let date: Date
        }
        let readings = Dictionary(grouping: samples) { Key(sourceID: $0.sourceID, date: $0.date) }
        return readings.values.flatMap { halves -> [HealthCandidate] in
            let ordered = halves.sorted { $0.uuid.uuidString < $1.uuid.uuidString }
            return zip(ordered.filter(\.isSystolic), ordered.filter { !$0.isSystolic }).map { high, low in
                HealthCandidate(externalID: "hk:bp:\(high.uuid.uuidString)", sourceName: high.sourceName,
                                start: high.date, end: high.date,
                                value: .bloodPressure(systolic: Int(high.mmHg.rounded()),
                                                      diastolic: Int(low.mmHg.rounded())))
            }
        }.sorted { $0.start < $1.start }
    }
}

// MARK: - Reconciling with what is stored

/// A stored entry, as far as matching needs it.
struct ExistingEntry {
    var type: HealthEntryType
    var externalID: String
    var start: Date
    var end: Date
    var day: Date
    var status: EntryStatus
    var isImported: Bool
    /// A confirmed manual night, long enough to be the day's main sleep.
    var isManualNight = false
    /// A manual night the user did not time by hand: an import may offer to replace it.
    var isReplaceable = false
}

enum HealthReconciler {
    /// Gives each candidate the `externalID` of the imported row that already holds the
    /// same event, and drops those the user has decided on or logged by hand. A night is
    /// not dropped for a manual one from the usual times: it is marked to be offered
    /// as a replacement, as is one that would be a second night beside a manual one.
    static func resolve(_ candidates: [HealthCandidate], existing: [ExistingEntry],
                        calendar: Calendar) -> [HealthCandidate] {
        /// A decided sleep of nap length never stands for a night: the user decided
        /// on the short sleep, not on the hours that arrived later.
        func isOutgrown(_ row: ExistingEntry, by c: HealthCandidate) -> Bool {
            guard c.type == .sleep, row.status != .suggested else { return false }
            let stored = row.end.timeIntervalSince(row.start)
            let found = c.end.timeIntervalSince(c.start)
            return stored < 180 * 60 && found >= 180 * 60 && found > 2 * stored
        }
        func matches(_ c: HealthCandidate, _ row: ExistingEntry) -> Bool {
            guard c.type == row.type, !isOutgrown(row, by: c) else { return false }
            switch c.type {
            case .sleep, .activity: return mostlyOverlap(c.start, c.end, row.start, row.end)
            case .daylight, .stress: return c.day(in: calendar) == row.day
            case .weight, .bloodPressure: return abs(c.start.timeIntervalSince(row.start)) <= 60
            }
        }
        func sameID(_ c: HealthCandidate, _ row: ExistingEntry) -> Bool {
            c.type == row.type && c.externalID == row.externalID
        }

        // Decided rows first, so they are preferred over suggestions.
        let imported = existing.filter { $0.isImported && $0.status != .suggested }
            + existing.filter { $0.isImported && $0.status == .suggested }
        var assigned: [Int: String] = [:]  // candidate index -> ID of the row it claimed
        var claimed: Set<Int> = []

        func pass(_ fits: (HealthCandidate, ExistingEntry) -> Bool) {
            for (index, candidate) in candidates.enumerated() where assigned[index] == nil {
                guard let row = imported.indices.first(where: {
                    !claimed.contains($0) && fits(candidate, imported[$0])
                }) else { continue }
                assigned[index] = imported[row].externalID
                claimed.insert(row)
            }
        }
        pass { sameID($0, $1) && matches($0, $1) }
        pass { matches($0, $1) }
        // A second sleep source can record a different part of the same night.
        pass { sameID($0, $1) && !isOutgrown($1, by: $0) }

        var taken = Set(assigned.values)
        return candidates.enumerated().compactMap { index, candidate in
            var result = candidate
            if let id = assigned[index] {
                result.externalID = id
                return result
            }
            var isNight = false
            if case let .sleep(asleepMinutes, isNap) = candidate.value {
                isNight = !isNap && asleepMinutes >= InsightDays.minimumMainSleep
            }
            if existing.contains(where: {
                $0.status != .suggested && !(isNight && $0.isReplaceable) && matches(candidate, $0)
            }) {
                return nil
            }
            result.replacesManual = isNight && existing.contains {
                $0.isManualNight && $0.day == candidate.day(in: calendar)
            }
            // An outgrown row keeps its ID, so the night needs another one.
            if taken.contains(result.externalID) || existing.contains(where: { sameID(candidate, $0) }) {
                result.externalID += ":\(Int(result.start.timeIntervalSince1970))"
            }
            taken.insert(result.externalID)
            return result
        }
    }
}
