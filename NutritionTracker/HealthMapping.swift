import Foundation

// Pure mapping from Apple Health samples to the entries the app stores.

enum HealthEntryType: Equatable {
    case sleep, activity, daylight, weight, bloodPressure
}

/// One entry the import would like to store.
struct HealthCandidate: Equatable {
    enum Value: Equatable {
        case sleep(asleepMinutes: Int, isNap: Bool)
        case workout(kind: ActivityKind, minutes: Int)
        case daylight(minutes: Int)
        case weight(kg: Double)
        case bloodPressure(systolic: Int, diastolic: Int)
    }

    var externalID: String
    var sourceName: String
    var start: Date
    var end: Date
    var value: Value

    var type: HealthEntryType {
        switch value {
        case .sleep: return .sleep
        case .workout: return .activity
        case .daylight: return .daylight
        case .weight: return .weight
        case .bloodPressure: return .bloodPressure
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
            + weights(samples.weights)
            + pressures(samples.pressures)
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

        func isNap(_ calendar: Calendar) -> Bool {
            asleep < 180 * 60 && (10..<20).contains(calendar.component(.hour, from: midpoint))
        }
    }

    /// Awake gaps up to this long stay within one session.
    private static let sessionGap: TimeInterval = 60 * 60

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

    private static func sleep(_ samples: [SleepSample], preferred: String?,
                              calendar: Calendar) -> [HealthCandidate] {
        let all = sessions(samples)

        let nightSessions = all.filter { !$0.isNap(calendar) }
        // Six hours on, an evening midpoint falls on the wake-up day.
        let byDay = Dictionary(grouping: nightSessions) {
            calendar.startOfDay(for: $0.midpoint.addingTimeInterval(6 * 3600))
        }
        let nights = byDay.keys.sorted().map { day -> HealthCandidate in
            let own = oneSource(byDay[day]!, preferred: preferred)
            return candidate(own, id: "hk:sleep:night:\(dayKey(day, calendar))", isNap: false)
        }

        let napClusters = clusters(all.filter { $0.isNap(calendar) }) { $0.overlaps($1) }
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
            return HealthCandidate(externalID: "hk:daylight:\(dayKey(day, calendar))",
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
}

enum HealthReconciler {
    /// Gives each candidate the `externalID` of the imported row that already holds the
    /// same event, and drops those the user has decided on or logged by hand.
    static func resolve(_ candidates: [HealthCandidate], existing: [ExistingEntry],
                        calendar: Calendar) -> [HealthCandidate] {
        func matches(_ c: HealthCandidate, _ row: ExistingEntry) -> Bool {
            guard c.type == row.type else { return false }
            switch c.type {
            case .sleep, .activity: return mostlyOverlap(c.start, c.end, row.start, row.end)
            case .daylight: return c.day(in: calendar) == row.day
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
        pass { sameID($0, $1) }

        var taken = Set(assigned.values)
        return candidates.enumerated().compactMap { index, candidate in
            var result = candidate
            if let id = assigned[index] {
                result.externalID = id
                return result
            }
            if existing.contains(where: { $0.status != .suggested && matches(candidate, $0) }) {
                return nil
            }
            if taken.contains(result.externalID) {
                result.externalID += ":\(Int(result.start.timeIntervalSince1970))"
            }
            taken.insert(result.externalID)
            return result
        }
    }
}
