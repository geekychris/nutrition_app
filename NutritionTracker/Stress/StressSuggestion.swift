import Foundation

// Turns Apple Health signals into a stress suggestion for one day. A suggestion is
// an offer with its evidence, never a fact: the user confirms or changes it.

struct StressSuggestion: Equatable {
    var level: Int
    /// What it rests on, one line each.
    var evidence: String
    var sourceName: String
}

enum StressSuggestionRules {
    /// The person's usual value is taken from this many days before the day.
    static let baselineDays = 30
    /// With fewer days of data than this there is no usual value, and no hint.
    static let minimumDays = 7
    /// HRV at or below this share of the usual is "well below" it.
    static let hrvRatio = 0.75
    /// A resting heart rate this many beats over the usual backs up an HRV hint.
    static let restingRise = 5.0

    /// The median of the days before `day`; nil with too few of them.
    static func baseline(_ readings: [DailyReading], before day: Date, calendar: Calendar) -> Double? {
        let end = calendar.startOfDay(for: day)
        let start = calendar.date(byAdding: .day, value: -baselineDays, to: end)!
        var byDay: [Date: Double] = [:]
        for reading in readings {
            let own = calendar.startOfDay(for: reading.day)
            if own >= start && own < end { byDay[own] = reading.value }
        }
        guard byDay.count >= minimumDays else { return nil }
        let sorted = byDay.values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The stress level a mood stands for. Valence is pleasantness rather than stress,
    /// so a label that names stress raises the level to at least 4.
    static func level(valence: Double, labels: Set<MoodLabel>) -> Int {
        let fromValence = 5 - band(valence)
        return labels.isEmpty ? fromValence : max(fromValence, 4)
    }

    static func suggestion(for day: Date, signals: StressSignals, calendar: Calendar) -> StressSuggestion? {
        let start = calendar.startOfDay(for: day)
        func compared(_ readings: [DailyReading]) -> (value: Double, usual: Double)? {
            guard let today = readings.last(where: { calendar.startOfDay(for: $0.day) == start }),
                  let usual = baseline(readings, before: start, calendar: calendar) else { return nil }
            return (today.value, usual)
        }

        var lines: [String] = []
        let lowVariability = compared(signals.hrv).flatMap { $0.value <= hrvRatio * $0.usual ? $0 : nil }
        if let low = lowVariability {
            lines.append("HRV \(rounded(low.value)) ms vs your usual \(rounded(low.usual))")
            // Exercise and illness raise it too, so it never speaks on its own.
            if let heart = compared(signals.restingHeartRate), heart.value >= heart.usual + restingRise {
                lines.append("Resting heart rate \(rounded(heart.value)) bpm vs your usual \(rounded(heart.usual))")
            }
        }

        if let mood = mood(of: start, in: signals.moods, calendar: calendar) {
            var first = "State of Mind: \(word(mood.valence))"
            let labels = MoodLabel.allCases.filter(mood.labels.contains).map { "\($0)" }
            if !labels.isEmpty { first += ", " + labels.joined(separator: ", ") }
            return StressSuggestion(level: level(valence: mood.valence, labels: mood.labels),
                                    evidence: ([first] + lines).joined(separator: "\n"),
                                    sourceName: mood.sourceName)
        }
        guard lowVariability != nil else { return nil }
        return StressSuggestion(level: 4, evidence: (["Possibly stressed"] + lines).joined(separator: "\n"),
                                sourceName: "Apple Health")
    }

    /// The day's own summary if there is one; otherwise the most stressful moment.
    private static func mood(of start: Date, in moods: [MoodSample], calendar: Calendar) -> MoodSample? {
        let own = moods.filter { calendar.startOfDay(for: $0.date) == start }
        if let daily = own.filter(\.isDailyMood).max(by: { $0.date < $1.date }) { return daily }
        func rank(_ mood: MoodSample) -> (Int, Date) {
            (level(valence: mood.valence, labels: mood.labels), mood.date)
        }
        return own.max { rank($0) < rank($1) }
    }

    /// 0 (very unpleasant) to 4 (very pleasant).
    private static func band(_ valence: Double) -> Int {
        if valence <= -0.6 { return 0 }
        if valence <= -0.2 { return 1 }
        if valence < 0.2 { return 2 }
        return valence < 0.6 ? 3 : 4
    }

    private static func word(_ valence: Double) -> String {
        ["very unpleasant", "unpleasant", "neutral", "pleasant", "very pleasant"][band(valence)]
    }

    private static func rounded(_ value: Double) -> Int {
        Int(value.rounded())
    }
}
