import Foundation

// Look-back insights. Everything here is plain data: the engine knows nothing about
// SwiftData or SwiftUI, and its findings are structured so the wording can change.

// MARK: - Input

struct DrinkEvent: Codable, Equatable, Sendable {
    var name: String
    var time: Date
    var caffeineMg: Double?  // nil = unknown, 0 = none
    var isAlcoholic: Bool
}

struct MealEvent: Codable, Equatable, Sendable {
    var time: Date
    /// Calories of the foods; nil when the meal has none.
    var foodCalories: Double?
    var drinks: [DrinkEvent] = []

    var hasFood: Bool { foodCalories != nil }
}

struct SleepSpan: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
    var asleepMinutes: Int
    var quality: Int?  // 1-5
}

struct ActivitySpan: Codable, Equatable, Sendable {
    var start: Date
    var minutes: Int
}

struct DaySunlight: Codable, Equatable, Sendable {
    var day: Date
    var minutes: Int
}

struct DayStress: Codable, Equatable, Sendable {
    var day: Date
    var level: Double  // 1-5
}

struct InsightInput: Codable, Equatable, Sendable {
    var meals: [MealEvent] = []
    var sleeps: [SleepSpan] = []
    var activities: [ActivitySpan] = []
    var sunlight: [DaySunlight] = []
    var stress: [DayStress] = []
    /// Start times of activity suggestions that have not been reviewed yet.
    var pendingActivities: [Date] = []
}

// MARK: - Findings

/// The order breaks ties in the ranking.
enum InsightFactor: String, Codable, CaseIterable, Sendable {
    case lateCaffeine, caffeineTotal, alcohol, lastMealTime, lastMealSize
    case activeMinutes, sunlight, stress, lateBedtime
}

enum InsightOutcome: String, Codable, CaseIterable, Sendable {
    case sleepMinutes, sleepQuality, stress

    /// The smallest difference worth showing: minutes, or points on a five-point rating.
    var meaningfulDifference: Double {
        self == .sleepMinutes ? 30 : 0.5
    }
}

/// Another factor that usually occurs on the same days (or, if `inverse`, on the other days).
struct Companion: Codable, Equatable, Sendable {
    var factor: InsightFactor
    var inverse: Bool
}

struct Finding: Codable, Equatable, Sendable {
    var factor: InsightFactor
    var outcome: InsightOutcome
    /// Mean of the with/high days minus mean of the without/low days.
    var difference: Double
    var withDays: [Date]
    var withoutDays: [Date]
    /// The value the days were split at: the median, or a fixed 30 minutes for activity
    /// and sunlight (for a late bedtime, the usual bedtime in minutes after midnight);
    /// nil for with/without factors.
    var splitValue: Double?
    /// True when "high" means at least `splitValue` rather than above it.
    var splitInclusive = false
    var companions: [Companion] = []

    var withCount: Int { withDays.count }
    var withoutCount: Int { withoutDays.count }
}

struct Coverage: Codable, Equatable, Sendable {
    var meals = 0
    var sleep = 0
    var activity = 0
    var sunlight = 0
    var stress = 0
    var unknownCaffeine = 0
    /// Days with no activity recorded that the activity comparison counts as inactive.
    var restDays = 0
}

enum InsightStatus: Codable, Equatable, Sendable {
    case needsNights(Int)
    case needsVariety
    case noPatterns
    case patterns
}

struct InsightReport: Codable, Equatable, Sendable {
    var periodDays: Int
    var findings: [Finding]
    var status: InsightStatus
    var coverage: Coverage
}

// MARK: - One day

/// How one day differs from the typical one. For `.lateCaffeine` the values are the time of
/// the last caffeine, in minutes after midnight, as they are for `.lastMealTime`.
struct Difference: Codable, Equatable, Sendable {
    var factor: InsightFactor
    var value: Double
    var typical: Double
    /// The drink concerned, where there is one.
    var drinkName: String?
    var drinkMinute: Int?
}

enum DayComparisonResult: Codable, Equatable, Sendable {
    case differences([Difference])
    case nothingStoodOut
    /// The day itself holds nothing that could be compared.
    case nothingLogged
    case notEnoughHistory
}
