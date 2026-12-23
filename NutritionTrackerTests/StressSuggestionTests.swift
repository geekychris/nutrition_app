import XCTest
import HealthKit

// Like the other test files, the sources under test are compiled into the bundle.

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

/// A time in March 2026, UTC. Day 0 and below roll back into February.
private func at(_ day: Int, _ hour: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
}

private func readings(_ days: ClosedRange<Int>, _ value: Double) -> [DailyReading] {
    days.map { DailyReading(day: at($0), value: value) }
}

private func mood(_ day: Int, _ hour: Int = 12, _ valence: Double, _ labels: Set<MoodLabel> = [],
                  daily: Bool = false) -> MoodSample {
    MoodSample(uuid: UUID(), date: at(day, hour), valence: valence, labels: labels,
               isDailyMood: daily, sourceName: "Health")
}

final class StressSuggestionTests: XCTestCase {
    private func suggestion(_ signals: StressSignals, day: Int = 40) -> StressSuggestion? {
        StressSuggestionRules.suggestion(for: at(day), signals: signals, calendar: utc)
    }

    private func baseline(_ readings: [DailyReading]) -> Double? {
        StressSuggestionRules.baseline(readings, before: at(40), calendar: utc)
    }

    func testBaselineNeedsSevenDays() {
        let today = DailyReading(day: at(40), value: 10)
        XCTAssertNil(baseline(readings(34...39, 45)))
        XCTAssertNil(suggestion(StressSignals(hrv: readings(34...39, 45) + [today])))
        XCTAssertEqual(baseline(readings(33...39, 45)), 45)
        XCTAssertEqual(suggestion(StressSignals(hrv: readings(33...39, 45) + [today]))?.level, 4)
    }

    func testBaselineIsMedianOfPrior30Days() {
        // Day 10 is the 30th day before day 40; day 9 and the day itself are outside.
        XCTAssertNil(baseline(readings(9...15, 45) + readings(40...40, 45)))
        XCTAssertEqual(baseline(readings(10...16, 45)), 45)
        XCTAssertEqual(baseline(readings(30...36, 45) + readings(37...37, 500)), 45)
        XCTAssertEqual(baseline(readings(32...35, 40) + readings(36...39, 50)), 45)
        // Several readings of one day are one day.
        XCTAssertNil(baseline((0..<7).map { DailyReading(day: at(39, $0), value: 45) }))
    }

    func testHRVThreshold() {
        let usual = readings(30...39, 40)
        XCTAssertNotNil(suggestion(StressSignals(hrv: usual + [DailyReading(day: at(40), value: 30)])))
        XCTAssertNil(suggestion(StressSignals(hrv: usual + [DailyReading(day: at(40), value: 30.1)])))

        let result = suggestion(StressSignals(hrv: readings(30...39, 45) + [DailyReading(day: at(40), value: 28)]))
        XCTAssertEqual(result, StressSuggestion(level: 4, evidence: "Possibly stressed\nHRV 28 ms vs your usual 45",
                                                sourceName: "Apple Health"))
    }

    func testRestingHeartRateOnlyCorroborates() {
        let heart = readings(30...39, 60)
        func signals(hrv: Double, heartToday: Double) -> StressSignals {
            StressSignals(hrv: readings(30...39, 45) + [DailyReading(day: at(40), value: hrv)],
                          restingHeartRate: heart + [DailyReading(day: at(40), value: heartToday)])
        }
        XCTAssertNil(suggestion(signals(hrv: 45, heartToday: 80)))
        XCTAssertEqual(suggestion(signals(hrv: 28, heartToday: 65))?.evidence,
                       "Possibly stressed\nHRV 28 ms vs your usual 45\nResting heart rate 65 bpm vs your usual 60")
        XCTAssertEqual(suggestion(signals(hrv: 28, heartToday: 64))?.evidence,
                       "Possibly stressed\nHRV 28 ms vs your usual 45")
    }

    func testMoodMapping() {
        let cases: [(Double, Int)] = [(-1, 5), (-0.6, 5), (-0.59, 4), (-0.2, 4), (-0.19, 3), (0, 3),
                                      (0.19, 3), (0.2, 2), (0.59, 2), (0.6, 1), (1, 1)]
        for (valence, level) in cases {
            XCTAssertEqual(StressSuggestionRules.level(valence: valence, labels: []), level, "\(valence)")
        }
        for label in MoodLabel.allCases {
            XCTAssertEqual(StressSuggestionRules.level(valence: 0.9, labels: [label]), 4)
            XCTAssertEqual(StressSuggestionRules.level(valence: -0.9, labels: [label]), 5)
        }
    }

    func testMoodPickAndCombination() {
        let daily = suggestion(StressSignals(moods: [mood(40, 9, -0.9), mood(40, 8, 0.5, daily: true)]))
        XCTAssertEqual(daily, StressSuggestion(level: 2, evidence: "State of Mind: pleasant", sourceName: "Health"))

        let momentary = suggestion(StressSignals(moods: [
            mood(40, 9, -0.9), mood(40, 18, 0.9), mood(39, 9, 0, [.worried])
        ]))
        XCTAssertEqual(momentary?.level, 5)

        let tie = suggestion(StressSignals(moods: [mood(40, 9, -0.3), mood(40, 18, 0.3, [.anxious, .stressed])]))
        XCTAssertEqual(tie?.evidence, "State of Mind: pleasant, stressed, anxious")

        let both = suggestion(StressSignals(
            moods: [mood(40, 12, 0.9, daily: true)],
            hrv: readings(30...39, 45) + [DailyReading(day: at(40), value: 28)]))
        XCTAssertEqual(both?.level, 1)
        XCTAssertEqual(both?.evidence, "State of Mind: very pleasant\nHRV 28 ms vs your usual 45")

        XCTAssertNil(suggestion(StressSignals(moods: [mood(39, 12, -1)])))
    }

    func testHealthKitMoodConversion() {
        let sample = HKStateOfMind(date: at(2, 9), kind: .dailyMood, valence: -0.5,
                                   labels: [.stressed, .anxious, .overwhelmed, .worried, .happy],
                                   associations: [])
        let converted = HealthKitDataSource.mood(from: sample, sourceName: "Health")
        XCTAssertEqual(converted.date, at(2, 9))
        XCTAssertEqual(converted.valence, -0.5)
        XCTAssertEqual(converted.labels, Set(MoodLabel.allCases))
        XCTAssertTrue(converted.isDailyMood)
        XCTAssertEqual(converted.uuid, sample.uuid)

        let momentary = HKStateOfMind(date: at(2, 9), kind: .momentaryEmotion, valence: 0.5,
                                      labels: [.calm], associations: [])
        let other = HealthKitDataSource.mood(from: momentary, sourceName: "Health")
        XCTAssertFalse(other.isDailyMood)
        XCTAssertTrue(other.labels.isEmpty)
    }
}
