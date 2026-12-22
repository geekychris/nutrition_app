import Foundation

/// Which factors tend to go with a different night, or a different next day.
enum InsightEngine {
    static let minimumDays = 14
    static let minimumPerGroup = 5
    static let maximumFindings = 5
    static let shuffles = 4999
    /// Chance of any false finding that is accepted, over all comparisons together.
    static let significance = 0.05
    /// |phi| from which two factors count as usually occurring together.
    static let together = 0.7
    static let lateBedtimeMargin = 60.0
    /// Active minutes from which a day counts as active: the common activity guideline
    /// (150 minutes a week) as a daily amount. A median split mixes active and inactive days.
    static let activeDayMinutes = 30.0
    /// Minutes from which a day has had daylight. The entry screen offers none, 15, 30 and
    /// 60 or more, too few values for a median to separate.
    static let daylightMinutes = 30.0
    /// There is no way to log a rest day, so a day with no activity counts as inactive when
    /// activity was recorded this many days before it or fewer. Older than that, the log
    /// may simply not be in use.
    static let restDayLookBack = 7

    /// The days of the period: the `periodDays` days before `today`.
    static func period(_ days: [DayRecord], periodDays: Int, today: Date, calendar: Calendar) -> [DayRecord] {
        let end = calendar.startOfDay(for: today)
        let start = InsightDays.day(end, adding: -periodDays, calendar: calendar)
        return days.filter { $0.day >= start && $0.day < end }
    }

    static func analyse(_ allDays: [DayRecord], periodDays: Int, today: Date, calendar: Calendar) -> InsightReport {
        let days = period(allDays, periodDays: periodDays, today: today, calendar: calendar)
        let (splitDays, restDays) = fillingRestDays(days, from: allDays, calendar: calendar)
        let splits = Dictionary(uniqueKeysWithValues: InsightFactor.allCases.map { ($0, Split($0, splitDays)) })

        var candidates: [(finding: Finding, with: [Double], without: [Double], seed: UInt64)] = []
        var comparisons = 0
        for (factorIndex, factor) in InsightFactor.allCases.enumerated() {
            let split = splits[factor]!
            for (outcomeIndex, outcome) in InsightOutcome.allCases.enumerated() {
                if factor == .stress, outcome == .stress { continue }
                var with: [Double] = [], without: [Double] = []
                var withDays: [Date] = [], withoutDays: [Date] = []
                for (day, high) in zip(days, split.high) {
                    guard let high, let value = value(of: outcome, day) else { continue }
                    if high {
                        with.append(value)
                        withDays.append(day.day)
                    } else {
                        without.append(value)
                        withoutDays.append(day.day)
                    }
                }
                guard with.count + without.count >= minimumDays,
                      with.count >= minimumPerGroup, without.count >= minimumPerGroup else { continue }
                comparisons += 1

                let difference = mean(with) - mean(without)
                guard abs(difference) >= outcome.meaningfulDifference - 1e-9 else { continue }
                let finding = Finding(
                    factor: factor, outcome: outcome, difference: difference,
                    withDays: withDays, withoutDays: withoutDays,
                    splitValue: split.value, splitInclusive: split.inclusive)
                candidates.append((finding, with, without, UInt64(factorIndex * 16 + outcomeIndex + 1)))
            }
        }

        func strength(_ finding: Finding) -> Double {
            abs(finding.difference) / finding.outcome.meaningfulDifference
        }
        // `candidates` is in factor order, which the offset keeps for ties.
        var passed = candidates
            .filter { permutationPasses($0.with, $0.without, comparisons: comparisons, seed: $0.seed) }
            .map(\.finding)
            .enumerated()
            .sorted { (strength($1.element), $0.offset) < (strength($0.element), $1.offset) }
            .map(\.element)

        var findings: [Finding] = []
        while !passed.isEmpty, findings.count < maximumFindings {
            var finding = passed.removeFirst()
            finding.companions = InsightFactor.allCases.compactMap { other in
                guard other != finding.factor,
                      let phi = phi(splits[finding.factor]!.high, splits[other]!.high),
                      abs(phi) >= together else { return nil }
                return Companion(factor: other, inverse: phi < 0)
            }
            let named = Set(finding.companions.map(\.factor))
            passed.removeAll { $0.outcome == finding.outcome && named.contains($0.factor) }
            findings.append(finding)
        }

        let coverage = Coverage(
            meals: days.filter { $0.hasIntake || $0.hasMeal }.count,
            sleep: days.filter { $0.sleepMinutes != nil }.count,
            activity: days.filter { $0.activeMinutes != nil }.count,
            sunlight: days.filter { $0.sunlight != nil }.count,
            stress: days.filter { $0.stress != nil }.count,
            unknownCaffeine: days.filter(\.unknownCaffeine).count,
            restDays: restDays)

        let nights = days.indices.filter { index in
            days[index].sleepMinutes != nil && InsightFactor.allCases.contains {
                // A late bedtime comes from the night itself, not from the day before it.
                $0 != .lateBedtime && splits[$0]!.high[index] != nil
            }
        }.count
        let status: InsightStatus
        if !findings.isEmpty {
            status = .patterns
        } else if nights < minimumDays {
            status = .needsNights(minimumDays - nights)
        } else if comparisons == 0 {
            status = .needsVariety
        } else {
            status = .noPatterns
        }
        return InsightReport(periodDays: periodDays, findings: findings, status: status, coverage: coverage)
    }

    // MARK: - Splitting the days

    /// The days with 0 active minutes on those taken to be rest days, for the activity
    /// comparison only. A day with a suggestion waiting for review stays unknown.
    private static func fillingRestDays(_ days: [DayRecord], from allDays: [DayRecord],
                                        calendar: Calendar) -> (days: [DayRecord], restDays: Int) {
        let recorded = Set(allDays.filter { $0.activeMinutes != nil }.map(\.day))
        var restDays = 0
        let filled = days.map { record in
            guard record.activeMinutes == nil, !record.activityPending,
                  (1...restDayLookBack).contains(where: {
                      recorded.contains(InsightDays.day(record.day, adding: -$0, calendar: calendar))
                  }) else { return record }
            var record = record
            record.activeMinutes = 0
            restDays += 1
            return record
        }
        return (filled, restDays)
    }

    private struct Split {
        /// Per day: with/high, without/low, or unknown.
        var high: [Bool?]
        var value: Double?
        var inclusive = false

        init(_ factor: InsightFactor, _ days: [DayRecord]) {
            switch factor {
            case .lateCaffeine:
                high = days.map(\.lateCaffeine)
            case .alcohol:
                high = days.map { $0.alcoholCount.map { $0 > 0 } }
            case .lateBedtime:
                let bedtimes = days.map { $0.bedtimeMinute.map(Double.init) }
                guard let usual = InsightEngine.median(bedtimes.compactMap { $0 }) else {
                    high = bedtimes.map { _ in nil }
                    return
                }
                value = usual
                high = bedtimes.map { $0.map { $0 > usual + InsightEngine.lateBedtimeMargin } }
            case .caffeineTotal:
                self = Split.byMedian(days.map(\.caffeineTotal))
            case .lastMealTime:
                self = Split.byMedian(days.map { $0.lastMealMinute.map(Double.init) })
            case .lastMealSize:
                self = Split.byMedian(days.map(\.lastMealCalories))
            case .activeMinutes:
                self = Split.byThreshold(days.map(\.activeMinutes), InsightEngine.activeDayMinutes)
            case .sunlight:
                self = Split.byThreshold(days.map(\.sunlight), InsightEngine.daylightMinutes)
            case .stress:
                self = Split.byMedian(days.map(\.stress))
            }
        }

        private init(high: [Bool?], value: Double?, inclusive: Bool) {
            self.high = high
            self.value = value
            self.inclusive = inclusive
        }

        /// High from `threshold` up; by the median when either side would be too small.
        private static func byThreshold(_ values: [Double?], _ threshold: Double) -> Split {
            let known = values.compactMap { $0 }
            let high = known.filter { $0 >= threshold }.count
            guard high >= InsightEngine.minimumPerGroup,
                  known.count - high >= InsightEngine.minimumPerGroup else { return byMedian(values) }
            return Split(high: values.map { $0.map { $0 >= threshold } }, value: threshold, inclusive: true)
        }

        /// High or low by the median.
        private static func byMedian(_ values: [Double?]) -> Split {
            let known = values.compactMap { $0 }
            guard let median = InsightEngine.median(known) else {
                return Split(high: values.map { _ in nil }, value: nil, inclusive: false)
            }
            // Many equal values can leave too few above the median.
            let inclusive = known.filter { $0 > median }.count < InsightEngine.minimumPerGroup
            return Split(high: values.map { $0.map { inclusive ? $0 >= median : $0 > median } },
                         value: median, inclusive: inclusive)
        }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func value(of outcome: InsightOutcome, _ day: DayRecord) -> Double? {
        switch outcome {
        case .sleepMinutes: return day.sleepMinutes
        case .sleepQuality: return day.sleepQuality
        case .stress: return day.nextStress
        }
    }

    /// Correlation of two yes/no series over the days where both are known.
    private static func phi(_ first: [Bool?], _ second: [Bool?]) -> Double? {
        var counts = [0.0, 0.0, 0.0, 0.0]
        for (a, b) in zip(first, second) {
            guard let a, let b else { continue }
            counts[(a ? 2 : 0) + (b ? 1 : 0)] += 1
        }
        guard counts.reduce(0, +) >= Double(minimumDays) else { return nil }
        let product = (counts[3] + counts[2]) * (counts[1] + counts[0])
            * (counts[3] + counts[1]) * (counts[2] + counts[0])
        guard product > 0 else { return nil }
        return (counts[3] * counts[0] - counts[2] * counts[1]) / product.squareRoot()
    }

    // MARK: - Permutation test

    /// Two-sided test of the difference of means: how often does shuffling the days between
    /// the two groups give a difference at least as large? Bonferroni over `comparisons`.
    static func permutationPasses(_ first: [Double], _ second: [Double], comparisons: Int, seed: UInt64) -> Bool {
        // p = (exceeding + 1) / (shuffles + 1) must not be above the corrected level.
        let level = significance / Double(max(comparisons, 1))
        let allowed = Int((level * Double(shuffles + 1) + 1e-9).rounded(.down)) - 1
        guard allowed >= 0, !first.isEmpty, !second.isEmpty else { return false }

        // Only the smaller group needs drawing.
        let (small, large) = first.count <= second.count ? (first, second) : (second, first)
        var all = small + large
        let total = all.reduce(0, +)
        let smallCount = small.count
        let largeCount = Double(large.count)
        let observed = abs(mean(small) - mean(large)) - 1e-9
        var random = ShuffleRandom(state: seed)

        return all.withUnsafeMutableBufferPointer { values in
            var exceeding = 0
            for _ in 0..<shuffles {
                var sum = 0.0
                for index in 0..<smallCount {
                    let other = index + Int(random.next() % UInt64(values.count - index))
                    values.swapAt(index, other)
                    sum += values[index]
                }
                if abs(sum / Double(smallCount) - (total - sum) / largeCount) >= observed {
                    exceeding += 1
                    if exceeding > allowed { return false }
                }
            }
            return true
        }
    }

    /// SplitMix64, seeded so the same days always give the same report.
    private struct ShuffleRandom {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
