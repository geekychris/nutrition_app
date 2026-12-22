#if DEBUG
import Foundation

// Scenario Lab (debug builds only): a scenario describes a made-up person, the effects
// planted in their data, and what a report over that data should say.

/// A calendar date without a time or a time zone (gregorian).
struct LocalDay: Codable, Hashable, Comparable {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The date it is in `timeZone` at the instant `date`.
    init(_ date: Date, timeZone: TimeZone) {
        let parts = LocalDay.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    /// Parses `yyyy-MM-dd`; nil if the text is not a real date between 2000 and 2100.
    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (2000...2100).contains(year), (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
        guard adding(days: 0) == self else { return nil }
    }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static let utc = calendar(TimeZone(identifier: "UTC")!)

    func adding(days: Int) -> LocalDay {
        let date = LocalDay.utc.date(from: DateComponents(year: year, month: month, day: day + days, hour: 12))!
        return LocalDay(date, timeZone: LocalDay.utc.timeZone)
    }

    /// 1 = Sunday ... 7 = Saturday.
    var weekday: Int {
        let date = LocalDay.utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        return LocalDay.utc.component(.weekday, from: date)
    }

    /// The instant `minutes` after midnight of this day in `timeZone`, by the wall clock.
    /// Minutes of 1440 and more fall on the following days.
    func date(minutes: Int = 0, in timeZone: TimeZone) -> Date {
        LocalDay.calendar(timeZone).date(from: DateComponents(
            year: year, month: month, day: day + minutes / 1440,
            hour: (minutes % 1440) / 60, minute: minutes % 60))!
    }

    static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

enum Factor: String, Codable, CaseIterable {
    case lateCaffeine, eveningAlcohol, lateBedtime, activeDay, highStress, lowSunlight
}

enum Outcome: String, Codable, CaseIterable {
    case sleepMinutes, sleepQuality
}

struct Effect: Codable, Equatable {
    var factor: Factor
    var outcome: Outcome
    /// Added to the outcome on days the factor is present.
    var delta: Double
    /// Standard deviation of extra day-to-day noise on the outcome, on every night.
    var noise: Double
}

struct Expectation: Codable, Equatable {
    enum Kind: String, Codable {
        case findEffects, nothingAcceptable, noCauseClaim, noPatterns, reportMissing, notEnoughData, correctDays
    }
    var kind: Kind
    var text: String
}

enum ScenarioDrinkKind: String, Codable {
    case coffee, tea, water, beer, wine
}

struct DrinkHabit: Codable, Equatable {
    var kind: ScenarioDrinkKind
    var time: String  // HH:mm; before 05:00 means after midnight
    var probability: Double
}

struct Habits: Codable, Equatable {
    var bedtime: String  // HH:mm; before 12:00 means after midnight
    var bedtimeSDMinutes: Double
    var sleepMinutes: Double
    var sleepSDMinutes: Double
    var sleepQuality: Double
    var sleepQualitySD: Double
    var mealTimes: [String]
    var drinks: [DrinkHabit]
    /// Replaces `drinks` on Friday and Saturday.
    var weekendDrinks: [DrinkHabit]?
    /// Replaces `bedtime` on Friday and Saturday.
    var weekendBedtime: String?
    var activeProbability: Double
    var lowSunlightProbability: Double
    /// Every Nth week is stressful; 0 means never.
    var stressfulEveryNthWeek: Int
}

/// Days (indexes from 0, inclusive) spent in another time zone.
struct TravelLeg: Codable, Equatable {
    var fromDay: Int
    var toDay: Int
    var timeZone: String
}

struct ScenarioError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

struct Scenario: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var seed: UInt64
    var days: Int
    var missingShare: Double
    /// `yyyy-MM-dd`, the last wake day; nil means the day the scenario is loaded.
    var endDate: String?
    /// Home time zone; nil means the device's.
    var timeZone: String?
    var travel: [TravelLeg]
    var habits: Habits
    var effects: [Effect]
    var expectation: Expectation

    static let maxImportBytes = 1_000_000

    static func decode(_ data: Data) throws -> Scenario {
        guard data.count <= maxImportBytes else {
            throw ScenarioError(message: "The file is larger than 1 MB.")
        }
        let scenario: Scenario
        do {
            scenario = try JSONDecoder().decode(Scenario.self, from: data)
        } catch let error as DecodingError {
            throw ScenarioError(message: "Not a scenario file: \(error)")
        }
        try scenario.validate()
        return scenario
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Minutes after midnight for `HH:mm`.
    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    func validate() throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw ScenarioError(message: message) }
        }
        func inRange(_ value: Double, _ range: ClosedRange<Double>, _ name: String) throws {
            // NaN and infinity are outside every range.
            try require(range.contains(value), "\(name) must be between \(range.lowerBound) and \(range.upperBound).")
        }
        func time(_ text: String) throws {
            try require(Scenario.minutes(text) != nil, "\"\(text)\" is not a time (HH:mm).")
        }
        func zone(_ identifier: String) throws {
            try require(TimeZone(identifier: identifier) != nil, "Unknown time zone \"\(identifier)\".")
        }

        try require((1...730).contains(days), "days must be between 1 and 730.")
        try inRange(missingShare, 0...1, "missingShare")
        if let endDate {
            try require(LocalDay(endDate) != nil, "\"\(endDate)\" is not a date (yyyy-MM-dd).")
        }
        if let timeZone { try zone(timeZone) }

        try require(travel.count <= 100, "Too many travel legs.")
        var previousEnd = -1
        for leg in travel.sorted(by: { $0.fromDay < $1.fromDay }) {
            try zone(leg.timeZone)
            try require(leg.fromDay >= 0 && leg.toDay >= leg.fromDay && leg.toDay < days,
                        "A travel leg is outside the scenario's days.")
            try require(leg.fromDay > previousEnd, "Travel legs overlap.")
            previousEnd = leg.toDay
        }

        try time(habits.bedtime)
        if let weekend = habits.weekendBedtime { try time(weekend) }
        try require(habits.mealTimes.count <= 24, "Too many meal times.")
        for meal in habits.mealTimes { try time(meal) }
        let drinks = habits.drinks + (habits.weekendDrinks ?? [])
        try require(drinks.count <= 100, "Too many drink habits.")
        for drink in drinks {
            try time(drink.time)
            try inRange(drink.probability, 0...1, "A drink probability")
        }
        try inRange(habits.bedtimeSDMinutes, 0...240, "bedtimeSDMinutes")
        try inRange(habits.sleepMinutes, 0...1440, "sleepMinutes")
        try inRange(habits.sleepSDMinutes, 0...600, "sleepSDMinutes")
        try inRange(habits.sleepQuality, 0...10, "sleepQuality")
        try inRange(habits.sleepQualitySD, 0...10, "sleepQualitySD")
        try inRange(habits.activeProbability, 0...1, "activeProbability")
        try inRange(habits.lowSunlightProbability, 0...1, "lowSunlightProbability")
        try require(habits.stressfulEveryNthWeek >= 0, "stressfulEveryNthWeek must not be negative.")

        try require(effects.count <= 50, "Too many effects.")
        for effect in effects {
            try inRange(effect.delta, -1000...1000, "An effect's delta")
            try inRange(effect.noise, 0...1000, "An effect's noise")
        }
    }
}

/// What the Lab's sliders edit: a scenario plus multipliers over its planted effects.
struct ScenarioDraft: Equatable {
    var base: Scenario
    var effectMultiplier = 1.0
    var noiseMultiplier = 1.0

    /// The scenario with the multipliers applied: what is loaded and exported.
    var scenario: Scenario {
        var scenario = base
        for index in scenario.effects.indices {
            scenario.effects[index].delta *= effectMultiplier
            scenario.effects[index].noise *= noiseMultiplier
        }
        // A shorter run drops the travel that no longer fits.
        scenario.travel = scenario.travel.compactMap { leg in
            guard leg.fromDay < scenario.days else { return nil }
            var leg = leg
            leg.toDay = min(leg.toDay, scenario.days - 1)
            return leg
        }
        return scenario
    }
}

enum ScenarioCatalog {
    /// Every `*.scenario.json` in the bundle, sorted by id.
    static func load(from bundle: Bundle) throws -> [Scenario] {
        let urls = bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        return try urls
            .filter { $0.lastPathComponent.hasSuffix(".scenario.json") }
            .map { try Scenario.decode(Data(contentsOf: $0)) }
            .sorted { $0.id < $1.id }
    }
}
#endif
