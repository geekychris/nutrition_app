#if DEBUG
import Foundation

// Deterministic: the same scenario, end day and time zone always give the same data.
// Every random value comes from its own stream, keyed by (seed, concern, day), so changing
// an effect or the missing share leaves every other value as it was.

// MARK: - Output

/// `day` in every record is the factor day it was generated for: the night in a
/// `SleepRecord` follows that day and ends on the next one.
struct FoodRecord: Codable, Equatable {
    var name: String
    var weight: Double
    var carbohydrates: Double
    var protein: Double
    var calories: Double
}

struct DrinkRecord: Codable, Equatable {
    var name: String
    var time: Date
    var volume: Double
    var carbohydrates: Double
    var protein: Double
    var calories: Double
    var isAlcoholic: Bool
    var caffeineMg: Double
}

struct MealRecord: Codable, Equatable {
    var day: LocalDay
    var name: String
    var time: Date
    var foods: [FoodRecord]
    var drinks: [DrinkRecord]
}

struct SleepRecord: Codable, Equatable {
    var day: LocalDay
    var start: Date
    var end: Date
    var asleepMinutes: Int
    var quality: Int
}

struct ActivityRecord: Codable, Equatable {
    var day: LocalDay
    var kind: String
    var start: Date
    var durationMinutes: Int
    var intensity: Int
}

struct SunlightRecord: Codable, Equatable {
    var day: LocalDay
    var minutes: Int
}

struct StressRecord: Codable, Equatable {
    var day: LocalDay
    var level: Int
}

struct MeasurementRecord: Codable, Equatable {
    var day: LocalDay
    var kind: String
    var timestamp: Date
    var weightKg: Double?
    var systolic: Int?
    var diastolic: Int?
}

enum DataCategory: String, Codable, CaseIterable {
    case meals, sleep, activity, sunlight, stress, weight, bloodPressure
}

/// The right answer: what was planted and what was then left out.
struct AnswerKey: Codable, Equatable {
    var scenarioID: String
    var effects: [Effect]
    var expectation: Expectation
    /// Keyed by `DataCategory`; the factor days whose entries were dropped.
    var missingByCategory: [String: [LocalDay]]
}

struct GeneratedData: Codable, Equatable {
    var meals: [MealRecord] = []
    var sleeps: [SleepRecord] = []
    var activities: [ActivityRecord] = []
    var sunlight: [SunlightRecord] = []
    var stress: [StressRecord] = []
    var measurements: [MeasurementRecord] = []
    var answerKey: AnswerKey
}

// MARK: - Randomness

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64, concern: String, day: Int) {
        // FNV-1a: `Hasher` differs between processes.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in concern.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        state = SplitMix64.mix(SplitMix64.mix(seed) ^ hash) &+ SplitMix64.mix(UInt64(bitPattern: Int64(day)))
    }

    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next() -> UInt64 {
        let value = SplitMix64.mix(state)
        state &+= 0x9E37_79B9_7F4A_7C15
        return value
    }

    /// In 0..<1.
    mutating func uniform() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    mutating func uniform(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * uniform()
    }

    /// In low...high.
    mutating func integer(_ low: Int, _ high: Int) -> Int {
        low + Int(next() % UInt64(high - low + 1))
    }

    /// Standard normal (Box-Muller).
    mutating func gaussian() -> Double {
        let u = 1 - uniform()
        let v = uniform()
        return (-2 * Foundation.log(u)).squareRoot() * Foundation.cos(2 * .pi * v)
    }

    /// Standard normal cut off at `limit` deviations, for habits that must stay believable.
    mutating func gaussian(limit: Double) -> Double {
        min(max(gaussian(), -limit), limit)
    }
}

// MARK: - Constants

private struct FoodInfo {
    let name: String
    let grams: Double
    let carbohydrates: Double  // per 100 g
    let protein: Double
    let calories: Double
}

private let breakfastFoods = [
    FoodInfo(name: "Oatmeal", grams: 250, carbohydrates: 12, protein: 2.5, calories: 71),
    FoodInfo(name: "Scrambled Eggs", grams: 120, carbohydrates: 1.6, protein: 10, calories: 149),
    FoodInfo(name: "Whole Wheat Toast", grams: 70, carbohydrates: 41, protein: 13, calories: 247),
    FoodInfo(name: "Greek Yogurt", grams: 170, carbohydrates: 3.6, protein: 10, calories: 59)
]
private let mainFoods = [
    FoodInfo(name: "Chicken Breast", grams: 150, carbohydrates: 0, protein: 31, calories: 165),
    FoodInfo(name: "Brown Rice", grams: 180, carbohydrates: 23, protein: 2.6, calories: 112),
    FoodInfo(name: "Salmon", grams: 140, carbohydrates: 0, protein: 20, calories: 208),
    FoodInfo(name: "Pasta", grams: 220, carbohydrates: 25, protein: 5, calories: 131),
    FoodInfo(name: "Mixed Salad", grams: 150, carbohydrates: 4, protein: 1.5, calories: 45),
    FoodInfo(name: "Lentil Soup", grams: 300, carbohydrates: 10, protein: 4.5, calories: 60)
]
private let snackFoods = [
    FoodInfo(name: "Apple", grams: 180, carbohydrates: 14, protein: 0.3, calories: 52),
    FoodInfo(name: "Cheese Sandwich", grams: 130, carbohydrates: 27, protein: 12, calories: 270)
]

private struct DrinkInfo {
    let name: String
    let volume: Double
    let carbohydrates: Double
    let protein: Double
    let calories: Double
    let isAlcoholic: Bool
    let caffeineMg: Double
}

private extension ScenarioDrinkKind {
    var info: DrinkInfo {
        switch self {
        case .coffee:
            return DrinkInfo(name: "Coffee", volume: 240, carbohydrates: 0, protein: 0.3, calories: 2,
                             isAlcoholic: false, caffeineMg: 95)
        case .tea:
            return DrinkInfo(name: "Black Tea", volume: 240, carbohydrates: 0.7, protein: 0, calories: 2,
                             isAlcoholic: false, caffeineMg: 47)
        case .water:
            return DrinkInfo(name: "Water", volume: 300, carbohydrates: 0, protein: 0, calories: 0,
                             isAlcoholic: false, caffeineMg: 0)
        case .beer:
            return DrinkInfo(name: "Beer", volume: 355, carbohydrates: 13, protein: 1.6, calories: 153,
                             isAlcoholic: true, caffeineMg: 0)
        case .wine:
            return DrinkInfo(name: "Red Wine", volume: 150, carbohydrates: 4, protein: 0.1, calories: 125,
                             isAlcoholic: true, caffeineMg: 0)
        }
    }
}

// MARK: - Generator

/// What one day did, in the terms effects are planted on. Times are minutes after the
/// day's midnight, so anything after the following midnight is 1440 or more.
private struct DayFacts {
    var lastCaffeine = -1
    var lastAlcohol = -1
    var bedtime = 0
    var activeMinutes = 0
    var stressLevel = 0
    var sunlightMinutes = 0

    func has(_ factor: Factor) -> Bool {
        switch factor {
        case .lateCaffeine: return lastCaffeine >= 15 * 60
        case .eveningAlcohol: return lastAlcohol >= 18 * 60
        case .lateBedtime: return bedtime >= 24 * 60 + 30
        case .activeDay: return activeMinutes >= 30
        case .highStress: return stressLevel >= 4
        case .lowSunlight: return sunlightMinutes < 30
        }
    }
}

enum ScenarioGenerator {
    /// `endDay` is the last wake day: there are `days` factor days before it and `days`
    /// nights. The scenario's own `endDate` and `timeZone` win over the arguments.
    static func generate(_ scenario: Scenario, endDay: LocalDay, timeZone: TimeZone) -> GeneratedData {
        let end = scenario.endDate.flatMap { LocalDay($0) } ?? endDay
        let home = scenario.timeZone.flatMap { TimeZone(identifier: $0) } ?? timeZone
        let habits = scenario.habits

        var data = GeneratedData(answerKey: AnswerKey(
            scenarioID: scenario.id, effects: scenario.effects,
            expectation: scenario.expectation, missingByCategory: [:]))

        func stream(_ concern: String, _ index: Int) -> SplitMix64 {
            SplitMix64(seed: scenario.seed, concern: concern, day: index)
        }

        var baseStream = stream("weight.base", 0)
        let baseWeight = baseStream.uniform(58, 88)
        let weightDrift = baseStream.uniform(-0.02, 0.02)  // kg per day

        for index in 0..<scenario.days {
            let day = end.adding(days: index - scenario.days)
            let leg = scenario.travel.first { (min($0.fromDay, $0.toDay)...$0.toDay).contains(index) }
            let zone = leg.flatMap { TimeZone(identifier: $0.timeZone) } ?? home
            let isWeekend = day.weekday == 6 || day.weekday == 7  // Friday, Saturday
            var facts = DayFacts()

            /// The planned time, nudged a few minutes. Food and drink at the same time move together.
            func intake(_ time: String) -> Int {
                var minutes = Scenario.minutes(time) ?? 0
                if minutes < 5 * 60 { minutes += 1440 }
                var jitter = stream("jitter.\(time)", index)
                return minutes + jitter.integer(-10, 10)
            }

            // Food
            var meals: [Int: MealRecord] = [:]
            var mealMinutes: [Int] = []
            func addMeal(at minutes: Int, name: String) {
                meals[minutes] = MealRecord(day: day, name: name,
                                            time: day.date(minutes: minutes, in: zone), foods: [], drinks: [])
                mealMinutes.append(minutes)
            }
            for time in habits.mealTimes {
                let minutes = intake(time)
                let clock = Scenario.minutes(time) ?? 0
                let (name, menu): (String, [FoodInfo])
                switch clock {
                case (4 * 60)..<(11 * 60): (name, menu) = ("Breakfast", breakfastFoods)
                case (11 * 60)..<(16 * 60): (name, menu) = ("Lunch", mainFoods)
                case (16 * 60)..<(22 * 60): (name, menu) = ("Dinner", mainFoods)
                default: (name, menu) = ("Snack", snackFoods)
                }
                if meals[minutes] == nil { addMeal(at: minutes, name: name) }
                var random = stream("food.\(time)", index)
                let first = random.integer(0, menu.count - 1)
                let second = (first + random.integer(1, menu.count - 1)) % menu.count
                for choice in [first, second] {
                    let food = menu[choice]
                    let grams = (food.grams * random.uniform(0.8, 1.2)).rounded()
                    let scale = grams / 100
                    meals[minutes]?.foods.append(FoodRecord(
                        name: food.name, weight: grams, carbohydrates: food.carbohydrates * scale,
                        protein: food.protein * scale, calories: food.calories * scale))
                }
            }

            // Drinks
            let drinkHabits = isWeekend ? (habits.weekendDrinks ?? habits.drinks) : habits.drinks
            for habit in drinkHabits {
                var random = stream("drink.\(habit.kind.rawValue).\(habit.time)", index)
                guard random.uniform() < habit.probability else { continue }
                let minutes = intake(habit.time)
                let info = habit.kind.info
                if meals[minutes] == nil { addMeal(at: minutes, name: "Drink") }
                meals[minutes]?.drinks.append(DrinkRecord(
                    name: info.name, time: day.date(minutes: minutes, in: zone), volume: info.volume,
                    carbohydrates: info.carbohydrates, protein: info.protein, calories: info.calories,
                    isAlcoholic: info.isAlcoholic, caffeineMg: info.caffeineMg))
                if info.caffeineMg > 0 { facts.lastCaffeine = max(facts.lastCaffeine, minutes) }
                if info.isAlcoholic { facts.lastAlcohol = max(facts.lastAlcohol, minutes) }
            }
            data.meals += mealMinutes.sorted().compactMap { meals[$0] }

            // Activity
            var activity = stream("activity", index)
            if activity.uniform() < habits.activeProbability {
                let kinds = ["run", "cycle", "strength", "swim", "walk"]
                let kind = kinds[activity.integer(0, kinds.count - 1)]
                let duration = activity.integer(30, 75)
                data.activities.append(ActivityRecord(
                    day: day, kind: kind, start: day.date(minutes: 17 * 60 + activity.integer(0, 90), in: zone),
                    durationMinutes: duration, intensity: activity.integer(2, 3)))
                facts.activeMinutes = duration
            } else if activity.uniform() < 0.5 {
                let duration = activity.integer(5, 20)
                data.activities.append(ActivityRecord(
                    day: day, kind: "walk", start: day.date(minutes: 12 * 60 + activity.integer(0, 90), in: zone),
                    durationMinutes: duration, intensity: 1))
                facts.activeMinutes = duration
            }

            // Sunlight
            var sun = stream("sunlight", index)
            facts.sunlightMinutes = sun.uniform() < habits.lowSunlightProbability
                ? sun.integer(5, 25) : sun.integer(35, 150)
            data.sunlight.append(SunlightRecord(day: day, minutes: facts.sunlightMinutes))

            // Stress
            var stress = stream("stress", index)
            let nth = habits.stressfulEveryNthWeek
            let stressfulWeek = nth > 0 && (index / 7) % nth == nth - 1
            facts.stressLevel = stressfulWeek ? stress.integer(4, 5) : stress.integer(1, 3)
            data.stress.append(StressRecord(day: day, level: facts.stressLevel))

            // Sleep
            let bedtimeText = isWeekend ? (habits.weekendBedtime ?? habits.bedtime) : habits.bedtime
            var bedtime = Scenario.minutes(bedtimeText) ?? 0
            if bedtime < 12 * 60 { bedtime += 1440 }
            var bed = stream("bedtime", index)
            bedtime += Int((habits.bedtimeSDMinutes * bed.gaussian(limit: 2.5)).rounded())
            facts.bedtime = bedtime

            var duration = stream("sleepMinutes", index)
            var quality = stream("sleepQuality", index)
            var minutesAsleep = habits.sleepMinutes + habits.sleepSDMinutes * duration.gaussian(limit: 3)
            var rating = habits.sleepQuality + habits.sleepQualitySD * quality.gaussian(limit: 3)
            for effect in scenario.effects {
                var noise = stream("noise.\(effect.factor.rawValue).\(effect.outcome.rawValue)", index)
                let change = (facts.has(effect.factor) ? effect.delta : 0) + effect.noise * noise.gaussian()
                switch effect.outcome {
                case .sleepMinutes: minutesAsleep += change
                case .sleepQuality: rating += change
                }
            }
            let asleep = Int(min(max(minutesAsleep.rounded(), 180), 720))
            var awake = stream("awake", index)
            let start = day.date(minutes: bedtime, in: zone)
            data.sleeps.append(SleepRecord(
                day: day, start: start,
                end: start.addingTimeInterval(Double(asleep + awake.integer(10, 40)) * 60),
                asleepMinutes: asleep, quality: Int(min(max(rating.rounded(), 1), 5))))

            // Body
            var body = stream("weight", index)
            let weight = baseWeight + weightDrift * Double(index) + 0.3 * body.gaussian(limit: 3)
            data.measurements.append(MeasurementRecord(
                day: day, kind: "weight", timestamp: day.date(minutes: 7 * 60 + body.integer(0, 30), in: zone),
                weightKg: (min(max(weight, 40), 150) * 10).rounded() / 10))
            if index % 3 == 0 {
                var pressure = stream("bloodPressure", index)
                let systolic = 118 + Int((6 * pressure.gaussian(limit: 3)).rounded())
                let diastolic = 76 + Int((4 * pressure.gaussian(limit: 3)).rounded())
                data.measurements.append(MeasurementRecord(
                    day: day, kind: "bloodPressure",
                    timestamp: day.date(minutes: 7 * 60 + 35 + pressure.integer(0, 20), in: zone),
                    systolic: systolic, diastolic: diastolic))
            }
        }

        dropMissing(from: &data, scenario: scenario)
        return data
    }

    /// What Apple Health would have held for the planted stress levels, with margins that
    /// make the answer exact: HRV is well below the usual 45 ms on levels 4 and 5 only.
    /// Kept out of `GeneratedData`, so it moves none of the other data. `today` gets a low
    /// reading of its own, so that the suggestion can be seen.
    static func stressSignals(_ data: GeneratedData, seed: UInt64, today: LocalDay,
                              timeZone: TimeZone) -> StressSignals {
        var signals = StressSignals()
        for record in data.stress where record.day < today {
            let index = record.day.year * 10_000 + record.day.month * 100 + record.day.day
            var hrv = SplitMix64(seed: seed, concern: "hrv", day: index)
            var heart = SplitMix64(seed: seed, concern: "restingHR", day: index)
            var mood = SplitMix64(seed: seed, concern: "mood", day: index)
            let isHigh = record.level >= 4
            let date = record.day.date(in: timeZone)
            signals.hrv.append(DailyReading(
                day: date, value: 45 * (isHigh ? hrv.uniform(0.5, 0.6) : hrv.uniform(0.9, 1.1))))
            signals.restingHeartRate.append(DailyReading(
                day: date, value: 60 + (isHigh ? heart.uniform(7, 10) : heart.uniform(-2, 2))))
            if mood.uniform() < 0.25 {
                signals.moods.append(MoodSample(
                    uuid: UUID(), date: date, valence: 0.4 * Double(3 - record.level),
                    labels: isHigh ? [.stressed] : [], isDailyMood: true, sourceName: "Scenario Lab"))
            }
        }
        signals.hrv.append(DailyReading(day: today.date(in: timeZone), value: 45 * 0.55))
        signals.restingHeartRate.append(DailyReading(day: today.date(in: timeZone), value: 68))
        return signals
    }

    /// Applied last: per category, exactly `round(share * days with entries)` days lose theirs.
    private static func dropMissing(from data: inout GeneratedData, scenario: Scenario) {
        func drop<Record>(_ records: inout [Record], _ category: DataCategory,
                          where belongs: (Record) -> Bool = { _ in true }, day: (Record) -> LocalDay) {
            var days = Set(records.filter(belongs).map(day)).sorted()
            var random = SplitMix64(seed: scenario.seed, concern: "missing.\(category.rawValue)", day: 0)
            // Fisher-Yates, so a larger share drops a superset of the days.
            for index in stride(from: days.count - 1, to: 0, by: -1) {
                days.swapAt(index, random.integer(0, index))
            }
            let count = Int((scenario.missingShare * Double(days.count)).rounded())
            let dropped = Set(days.prefix(count))
            records.removeAll { belongs($0) && dropped.contains(day($0)) }
            data.answerKey.missingByCategory[category.rawValue] = dropped.sorted()
        }
        drop(&data.meals, .meals) { $0.day }
        drop(&data.sleeps, .sleep) { $0.day }
        drop(&data.activities, .activity) { $0.day }
        drop(&data.sunlight, .sunlight) { $0.day }
        drop(&data.stress, .stress) { $0.day }
        drop(&data.measurements, .weight, where: { $0.kind == "weight" }) { $0.day }
        drop(&data.measurements, .bloodPressure, where: { $0.kind == "bloodPressure" }) { $0.day }
    }
}
#endif
