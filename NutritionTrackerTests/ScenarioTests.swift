#if DEBUG
import XCTest
import SwiftData

// Like the other tests, the sources under test are compiled into the bundle, and so are
// the built-in scenario files.

private let utcZone = TimeZone(identifier: "UTC")!
private let newYorkZone = TimeZone(identifier: "America/New_York")!
private let fixedEndDay = LocalDay(year: 2026, month: 6, day: 30)

private var utc: Calendar { LocalDay.calendar(utcZone) }

private let builtInIDs = [
    "active-days", "confounded", "evening-alcohol", "late-caffeine", "late-caffeine-mild", "low-sunlight",
    "new-user", "nothing-going-on", "shift-worker", "sparse-logger", "stressful-weeks", "traveller", "two-causes"
]

private final class BundleToken {}

private func builtIns() throws -> [Scenario] {
    try ScenarioCatalog.load(from: Bundle(for: BundleToken.self))
}

private func builtIn(_ id: String) throws -> Scenario {
    try XCTUnwrap(builtIns().first { $0.id == id }, id)
}

private func generate(_ scenario: Scenario) -> GeneratedData {
    ScenarioGenerator.generate(scenario, endDay: fixedEndDay, timeZone: utcZone)
}

private func complete(_ scenario: Scenario) -> Scenario {
    var scenario = scenario
    scenario.missingShare = 0
    return scenario
}

/// The days each factor was present, worked out from the output records alone (UTC).
private func factorDays(_ data: GeneratedData) -> [Factor: Set<LocalDay>] {
    func minutes(_ date: Date, after day: LocalDay) -> Double {
        date.timeIntervalSince(day.date(in: utcZone)) / 60
    }
    var days: [Factor: Set<LocalDay>] = [:]
    for factor in Factor.allCases { days[factor] = [] }
    for meal in data.meals {
        for drink in meal.drinks {
            if drink.caffeineMg > 0, minutes(drink.time, after: meal.day) >= 15 * 60 {
                days[.lateCaffeine]!.insert(meal.day)
            }
            if drink.isAlcoholic, minutes(drink.time, after: meal.day) >= 18 * 60 {
                days[.eveningAlcohol]!.insert(meal.day)
            }
        }
    }
    for sleep in data.sleeps where minutes(sleep.start, after: sleep.day) >= 24 * 60 + 30 {
        days[.lateBedtime]!.insert(sleep.day)
    }
    days[.activeDay] = Set(data.activities.filter { $0.durationMinutes >= 30 }.map(\.day))
    days[.highStress] = Set(data.stress.filter { $0.level >= 4 }.map(\.day))
    days[.lowSunlight] = Set(data.sunlight.filter { $0.minutes < 30 }.map(\.day))
    return days
}

private func outcomeValue(_ outcome: Outcome, _ sleep: SleepRecord) -> Double {
    switch outcome {
    case .sleepMinutes: return Double(sleep.asleepMinutes)
    case .sleepQuality: return Double(sleep.quality)
    }
}

private struct Split {
    var present: [Double]
    var absent: [Double]

    init(_ data: GeneratedData, _ factor: Factor, _ outcome: Outcome) {
        let days = factorDays(data)[factor]!
        present = data.sleeps.filter { days.contains($0.day) }.map { outcomeValue(outcome, $0) }
        absent = data.sleeps.filter { !days.contains($0.day) }.map { outcomeValue(outcome, $0) }
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func variance(_ values: [Double]) -> Double {
        let mean = mean(values)
        return values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
    }

    var difference: Double { Split.mean(present) - Split.mean(absent) }

    /// Welch's t statistic.
    var t: Double {
        difference / (Split.variance(present) / Double(present.count)
                      + Split.variance(absent) / Double(absent.count)).squareRoot()
    }
}

private func fingerprint(_ data: GeneratedData) throws -> UInt64 {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(data).reduce(0xcbf2_9ce4_8422_2325) {
        ($0 ^ UInt64($1)) &* 0x100_0000_01b3
    }
}

/// The factor day of every record, per category.
private func entryDays(_ data: GeneratedData) -> [DataCategory: Set<LocalDay>] {
    [
        .meals: Set(data.meals.map(\.day)),
        .sleep: Set(data.sleeps.map(\.day)),
        .activity: Set(data.activities.map(\.day)),
        .sunlight: Set(data.sunlight.map(\.day)),
        .stress: Set(data.stress.map(\.day)),
        .weight: Set(data.measurements.filter { $0.kind == "weight" }.map(\.day)),
        .bloodPressure: Set(data.measurements.filter { $0.kind == "bloodPressure" }.map(\.day))
    ]
}

// MARK: - Generator

final class ScenarioGeneratorTests: XCTestCase {
    func testAllBuiltInScenariosLoad() throws {
        let scenarios = try builtIns()
        XCTAssertEqual(scenarios.map(\.id), builtInIDs)
        for scenario in scenarios {
            XCTAssertNoThrow(try scenario.validate(), scenario.id)
            XCTAssertEqual(scenario.days, scenario.id == "new-user" ? 6 : 90, scenario.id)
            XCTAssertEqual(try Scenario.decode(scenario.encoded()), scenario)
        }
    }

    func testSameSeedGivesIdenticalData() throws {
        for scenario in try builtIns() {
            XCTAssertEqual(generate(scenario), generate(scenario), scenario.id)
            var other = scenario
            other.seed += 1
            XCTAssertNotEqual(generate(scenario), generate(other), scenario.id)
        }
        // Pinned: catches randomness that differs between processes.
        XCTAssertEqual(try fingerprint(generate(builtIn("late-caffeine"))), 16_747_594_937_233_217_889)
    }

    func testEachPlantedEffectIsPlanted() throws {
        for builtInScenario in try builtIns() {
            let scenario = complete(builtInScenario)
            for (index, effect) in scenario.effects.enumerated() {
                var without = scenario
                without.effects[index].delta = 0
                let planted = generate(scenario)
                let days = factorDays(planted)[effect.factor]!
                var differences: [Double] = []
                for (with, plain) in zip(planted.sleeps, generate(without).sleeps) {
                    XCTAssertEqual(with.day, plain.day)
                    let difference = outcomeValue(effect.outcome, with) - outcomeValue(effect.outcome, plain)
                    if days.contains(with.day) {
                        differences.append(difference)
                    } else {
                        XCTAssertEqual(difference, 0, "\(scenario.id) \(with.day)")
                    }
                }
                XCTAssertFalse(differences.isEmpty, scenario.id)
                XCTAssertEqual(differences.reduce(0, +) / Double(differences.count), effect.delta,
                               accuracy: effect.outcome == .sleepMinutes ? 1 : 0.25,
                               "\(scenario.id) \(effect.factor) \(effect.outcome)")
            }
        }
    }

    func testStrongEffectsAreVisibleInTheData() throws {
        let strong = ["late-caffeine", "evening-alcohol", "active-days", "stressful-weeks",
                      "low-sunlight", "two-causes", "confounded"]
        for id in strong {
            let scenario = try builtIn(id)
            let data = generate(scenario)
            XCTAssertFalse(scenario.effects.isEmpty, id)
            for effect in scenario.effects {
                let split = Split(data, effect.factor, effect.outcome)
                let label = "\(id) \(effect.factor) \(effect.outcome)"
                XCTAssertGreaterThanOrEqual(split.present.count, 15, label)
                XCTAssertGreaterThanOrEqual(split.absent.count, 15, label)
                XCTAssertEqual(split.difference.sign, effect.delta.sign, label)
                XCTAssertGreaterThanOrEqual(abs(split.difference), 0.6 * abs(effect.delta), label)
                XCTAssertGreaterThanOrEqual(abs(split.t), 3, label)
            }
        }
    }

    func testMildEffectIsSmallAndNoisy() throws {
        let effect = try XCTUnwrap(builtIn("late-caffeine-mild").effects.first)
        XCTAssertLessThanOrEqual(abs(effect.delta), 15)
        XCTAssertGreaterThanOrEqual(effect.noise, 3 * abs(effect.delta))
    }

    func testNothingGoingOnHasNoPatterns() throws {
        let scenario = try builtIn("nothing-going-on")
        XCTAssertTrue(scenario.effects.isEmpty)
        let data = generate(scenario)
        var tested = 0
        for factor in Factor.allCases {
            for outcome in Outcome.allCases {
                let split = Split(data, factor, outcome)
                guard split.present.count >= 5, split.absent.count >= 5 else { continue }
                tested += 1
                XCTAssertLessThan(abs(split.t), 2.5, "\(factor) \(outcome)")
            }
        }
        XCTAssertGreaterThanOrEqual(tested, 10)
    }

    func testConfoundedCausesAreInseparable() throws {
        let scenario = try builtIn("confounded")
        let data = generate(scenario)
        let days = factorDays(data)
        XCTAssertEqual(days[.eveningAlcohol], days[.lateBedtime])
        XCTAssertEqual(Set(days[.lateBedtime]!.map(\.weekday)), [6, 7])
        XCTAssertEqual(scenario.effects.map(\.factor), [.lateBedtime])
        XCTAssertGreaterThanOrEqual(abs(Split(data, .eveningAlcohol, .sleepQuality).t), 3)
        XCTAssertEqual(scenario.expectation.kind, .noCauseClaim)
    }

    func testMissingShareIsAsAsked() throws {
        let scenario = try builtIn("late-caffeine")
        let full = generate(complete(scenario))
        let fullDays = entryDays(full)
        for share in [0.0, 0.3, 0.6, 0.9] {
            var sparse = scenario
            sparse.missingShare = share
            let data = generate(sparse)
            let days = entryDays(data)
            for category in DataCategory.allCases {
                let count = fullDays[category]!.count
                XCTAssertEqual(days[category]!.count, count - Int((share * Double(count)).rounded()),
                               "\(category) \(share)")
                XCTAssertEqual(Set(data.answerKey.missingByCategory[category.rawValue] ?? []),
                               fullDays[category]!.subtracting(days[category]!), "\(category) \(share)")
            }
            // Nothing invented or altered: what survives is what the full run has for those days.
            XCTAssertEqual(data.meals, full.meals.filter { days[.meals]!.contains($0.day) })
            XCTAssertEqual(data.sleeps, full.sleeps.filter { days[.sleep]!.contains($0.day) })
            XCTAssertEqual(data.activities, full.activities.filter { days[.activity]!.contains($0.day) })
            XCTAssertEqual(data.sunlight, full.sunlight.filter { days[.sunlight]!.contains($0.day) })
            XCTAssertEqual(data.stress, full.stress.filter { days[.stress]!.contains($0.day) })
            XCTAssertEqual(data.measurements, full.measurements.filter {
                days[$0.kind == "weight" ? .weight : .bloodPressure]!.contains($0.day)
            })
        }
        XCTAssertEqual(try builtIn("sparse-logger").missingShare, 0.6)
    }

    func testHealthSignalsMatchPlantedStress() throws {
        for builtInScenario in try builtIns() {
            let data = generate(complete(builtInScenario))
            func signals() -> StressSignals {
                ScenarioGenerator.stressSignals(data, seed: builtInScenario.seed, today: fixedEndDay,
                                                timeZone: utcZone)
            }
            let made = signals()
            XCTAssertEqual(made.hrv.map(\.value), signals().hrv.map(\.value))
            XCTAssertEqual(made.moods.map(\.date), signals().moods.map(\.date))
            // Scenarios with their own end date have days after the fixed "today".
            let records = data.stress.filter { $0.day < fixedEndDay }
            for (index, record) in records.enumerated() where index >= StressSuggestionRules.minimumDays {
                let day = record.day.date(in: utcZone)
                let hrvOnly = StressSignals(hrv: made.hrv, restingHeartRate: made.restingHeartRate)
                let hint = StressSuggestionRules.suggestion(for: day, signals: hrvOnly, calendar: utc)
                XCTAssertEqual(hint != nil, record.level >= 4, "\(builtInScenario.id) \(record.day)")
            }
            for mood in made.moods {
                let record = try XCTUnwrap(records.first { $0.day.date(in: utcZone) == mood.date })
                XCTAssertEqual(StressSuggestionRules.level(valence: mood.valence, labels: mood.labels),
                               record.level, builtInScenario.id)
            }
        }
    }

    func testNewUserHasSixDays() throws {
        let data = generate(try builtIn("new-user"))
        XCTAssertEqual(data.sleeps.count, 6)
        let first = fixedEndDay.adding(days: -6)
        let window = first.date(in: utcZone)..<fixedEndDay.adding(days: 1).date(in: utcZone)
        let times = data.meals.map(\.time) + data.meals.flatMap { $0.drinks.map(\.time) }
            + data.sleeps.flatMap { [$0.start, $0.end] } + data.activities.map(\.start)
            + data.measurements.map(\.timestamp)
        XCTAssertTrue(times.allSatisfy { window.contains($0) })
        let days = data.sunlight.map(\.day) + data.stress.map(\.day)
        XCTAssertTrue(days.allSatisfy { $0 >= first && $0 < fixedEndDay })
    }

    func testValuesStayPlausible() throws {
        var scenarios = try builtIns()
        for scenario in scenarios {
            var draft = ScenarioDraft(base: scenario, effectMultiplier: 2, noiseMultiplier: 3)
            draft.base.days = 365
            scenarios.append(draft.scenario)
        }
        for scenario in scenarios {
            try scenario.validate()
            let data = generate(scenario)
            let last = scenario.endDate.flatMap { LocalDay($0) } ?? fixedEndDay
            // The end of the last day, in the home zone.
            let limit = last.adding(days: 1).date(in: scenario.timeZone.flatMap { TimeZone(identifier: $0) } ?? utcZone)
            let id = "\(scenario.id) \(scenario.days)"
            var previousEnd = Date.distantPast
            for sleep in data.sleeps {
                XCTAssertTrue((180...720).contains(sleep.asleepMinutes), id)
                XCTAssertLessThanOrEqual(Double(sleep.asleepMinutes) * 60, sleep.end.timeIntervalSince(sleep.start), id)
                XCTAssertTrue((1...5).contains(sleep.quality), id)
                XCTAssertGreaterThanOrEqual(sleep.start, previousEnd, id)
                XCTAssertLessThan(sleep.end, limit, id)
                previousEnd = sleep.end
            }
            XCTAssertTrue(data.stress.allSatisfy { (1...5).contains($0.level) }, id)
            XCTAssertTrue(data.sunlight.allSatisfy { (0...600).contains($0.minutes) }, id)
            for activity in data.activities {
                XCTAssertTrue((5...240).contains(activity.durationMinutes), id)
                XCTAssertLessThan(activity.start, limit, id)
            }
            for meal in data.meals {
                XCTAssertLessThan(meal.time, limit, id)
                XCTAssertFalse(meal.foods.isEmpty && meal.drinks.isEmpty, id)
                let calories = meal.foods.reduce(0) { $0 + $1.calories } + meal.drinks.reduce(0) { $0 + $1.calories }
                // A drink on its own (black coffee) is rightly next to nothing.
                XCTAssertTrue(((meal.foods.isEmpty ? 0 : 50)...1500).contains(calories), "\(id) \(calories)")
                for food in meal.foods {
                    XCTAssertTrue(food.weight > 0 && food.carbohydrates >= 0 && food.protein >= 0, id)
                }
                for drink in meal.drinks {
                    XCTAssertTrue((30...750).contains(drink.volume), id)
                    XCTAssertTrue((0...400).contains(drink.caffeineMg), id)
                    XCTAssertTrue(drink.carbohydrates >= 0 && drink.protein >= 0 && drink.calories >= 0, id)
                    XCTAssertLessThan(drink.time, limit, id)
                }
            }
            for measurement in data.measurements {
                XCTAssertLessThan(measurement.timestamp, limit, id)
                if measurement.kind == "weight" {
                    XCTAssertTrue((40...150).contains(try XCTUnwrap(measurement.weightKg)), id)
                } else {
                    let systolic = try XCTUnwrap(measurement.systolic)
                    let diastolic = try XCTUnwrap(measurement.diastolic)
                    XCTAssertTrue((90...160).contains(systolic), id)
                    XCTAssertTrue((55...100).contains(diastolic), id)
                    XCTAssertGreaterThan(systolic, diastolic, id)
                }
            }
        }
    }

    func testDraftAppliesMultipliersAndTrimsTravel() throws {
        var draft = ScenarioDraft(base: try builtIn("late-caffeine"), effectMultiplier: 0.5, noiseMultiplier: 2)
        XCTAssertEqual(draft.scenario.effects.first?.delta, -22.5)
        XCTAssertEqual(draft.scenario.effects.first?.noise, 20)
        draft = ScenarioDraft(base: try builtIn("traveller"))
        draft.base.days = 34
        XCTAssertEqual(draft.scenario.travel.map(\.toDay), [33])
        XCTAssertNoThrow(try draft.scenario.validate())
    }
}

// MARK: - Loading

@MainActor
final class ScenarioLoadingTests: XCTestCase {
    private func load(_ session: ScenarioSession, _ scenario: Scenario, calendar: Calendar = utc) throws {
        try session.load(scenario, endDay: fixedEndDay, timeZone: calendar.timeZone, calendar: calendar)
    }

    private func count<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<T>())
    }

    func testShiftWorkerSleepBelongsToWakeDay() throws {
        let scenario = try builtIn("shift-worker")
        for sleep in generate(scenario).sleeps {
            XCTAssertTrue(utc.isDate(sleep.start, inSameDayAs: sleep.end))
            XCTAssertTrue((7...10).contains(utc.component(.hour, from: sleep.start)))
            XCTAssertTrue((13...18).contains(utc.component(.hour, from: sleep.end)))
            XCTAssertEqual(WellbeingDay.forSleep(end: sleep.end, calendar: utc),
                           sleep.day.adding(days: 1).date(in: utcZone))
        }
        let session = ScenarioSession()
        try load(session, scenario)
        let container = try XCTUnwrap(session.loaded?.container)
        let store = WellbeingStore(context: container.mainContext, calendar: utc)
        for offset in 0..<90 {
            let wakeDay = fixedEndDay.adding(days: -offset)
            XCTAssertEqual(try store.sleep(on: wakeDay.date(minutes: 720, in: utcZone)).count, 1, "\(wakeDay)")
        }
    }

    func testTravellerNightsSurviveZonesAndDST() throws {
        let scenario = try builtIn("traveller")
        XCTAssertEqual(scenario.endDate, "2026-04-15")
        XCTAssertEqual(scenario.timeZone, "America/New_York")
        let data = generate(scenario)
        XCTAssertEqual(data.sleeps.count, 90)
        var previousEnd = Date.distantPast
        for sleep in data.sleeps {
            XCTAssertGreaterThanOrEqual(sleep.start, previousEnd)
            XCTAssertTrue((3.0...12.0).contains(sleep.end.timeIntervalSince(sleep.start) / 3600))
            previousEnd = sleep.end
        }

        let end = LocalDay(year: 2026, month: 4, day: 15)
        let factorDayList = (0..<90).map { end.adding(days: $0 - 90) }
        for transition in [LocalDay(year: 2026, month: 3, day: 8), LocalDay(year: 2026, month: 3, day: 29)] {
            XCTAssertTrue(factorDayList.contains(transition))
        }
        // Bedtime stays around 23:00 by the clock of wherever the person is.
        for (index, identifier) in [(29, "America/New_York"), (33, "America/Los_Angeles"),
                                    (75, "Europe/London"), (85, "America/New_York")] {
            let local = LocalDay.calendar(try XCTUnwrap(TimeZone(identifier: identifier)))
            let hour = local.component(.hour, from: data.sleeps[index].start)
            XCTAssertTrue([22, 23, 0].contains(hour), "\(identifier) \(hour)")
        }

        let home = LocalDay.calendar(newYorkZone)
        let session = ScenarioSession()
        try load(session, scenario, calendar: home)
        let container = try XCTUnwrap(session.loaded?.container)
        let store = WellbeingStore(context: container.mainContext, calendar: home)
        for day in factorDayList {
            let factorDay = day.date(minutes: 720, in: newYorkZone)
            let wakeDay = day.adding(days: 1).date(minutes: 720, in: newYorkZone)
            XCTAssertEqual(try store.sleep(on: wakeDay).count, 1, "\(day)")
            XCTAssertEqual(try store.sunlight(on: factorDay).count, 1, "\(day)")
            XCTAssertEqual(try store.stress(on: factorDay).count, 1, "\(day)")
        }
    }

    func testLoaderWritesEverything() throws {
        let scenario = try builtIn("late-caffeine")
        let data = generate(scenario)
        let session = ScenarioSession()
        try load(session, scenario)
        let loaded = try XCTUnwrap(session.loaded)
        let context = loaded.container.mainContext
        XCTAssertEqual(loaded.counts, RecordCounts(data))
        XCTAssertEqual(try count(Meal.self, in: context), loaded.counts.meals)
        XCTAssertEqual(try count(FoodItem.self, in: context), loaded.counts.foods)
        XCTAssertEqual(try count(Drink.self, in: context), loaded.counts.drinks)
        XCTAssertEqual(try count(SleepEntry.self, in: context), loaded.counts.sleeps)
        XCTAssertEqual(try count(ActivityEntry.self, in: context), loaded.counts.activities)
        XCTAssertEqual(try count(SunlightEntry.self, in: context), loaded.counts.sunlight)
        // Plus today's suggestion from the made-up Health signals.
        XCTAssertEqual(try count(StressEntry.self, in: context), loaded.counts.stress + 1)
        XCTAssertEqual(loaded.stressSuggestion?.level, 4)
        XCTAssertEqual(loaded.stressSuggestion?.evidence.contains("HRV"), true)
        let suggested = try context.fetch(FetchDescriptor<StressEntry>()).filter { $0.status == .suggested }
        XCTAssertEqual(suggested.map(\.source), [.appleHealth])
        XCTAssertEqual(try count(BodyMeasurement.self, in: context), loaded.counts.measurements)

        let drinks = try context.fetch(FetchDescriptor<Drink>())
        XCTAssertTrue(drinks.allSatisfy { $0.meal != nil })
        XCTAssertTrue(try context.fetch(FetchDescriptor<FoodItem>()).allSatisfy { $0.meal != nil })
        let late = try XCTUnwrap(data.meals.flatMap(\.drinks).first {
            $0.caffeineMg > 0 && utc.component(.hour, from: $0.time) >= 15
        })
        let stored = try XCTUnwrap(drinks.first { $0.timestamp == late.time })
        XCTAssertEqual(stored.caffeineMg, late.caffeineMg)
    }

    func testNewUserGetsNoStressSuggestion() throws {
        let session = ScenarioSession()
        try load(session, try builtIn("new-user"))
        let loaded = try XCTUnwrap(session.loaded)
        XCTAssertNil(loaded.stressSuggestion)
        XCTAssertEqual(try count(StressEntry.self, in: loaded.container.mainContext), loaded.counts.stress)
    }

    func testEveryLabStoreIsInMemoryWithoutCloudKit() throws {
        let session = ScenarioSession()
        try load(session, builtIn("new-user"))
        let configurations = try XCTUnwrap(session.loaded?.container).configurations
        XCTAssertEqual(configurations.count, 2)
        for configuration in configurations {
            XCTAssertTrue(configuration.isStoredInMemoryOnly)
            XCTAssertNil(configuration.cloudKitContainerIdentifier)
        }
    }

    /// Every stored value of the eight model types, in a stable order.
    private func snapshot(_ container: ModelContainer) throws -> [String] {
        let context = ModelContext(container)
        var rows: [String] = []
        for meal in try context.fetch(FetchDescriptor<Meal>()) {
            rows.append("meal \(meal.id) \(meal.name) \(meal.timestamp) \(Array(meal.photoData ?? Data()))")
        }
        for food in try context.fetch(FetchDescriptor<FoodItem>()) {
            rows.append("food \(food.id) \(food.name) \(food.weight) \(food.nutrition) \(food.meal?.name ?? "-")")
        }
        for drink in try context.fetch(FetchDescriptor<Drink>()) {
            rows.append("drink \(drink.id) \(drink.name) \(drink.volume) \(drink.nutrition) "
                        + "\(drink.timestamp) \(drink.caffeineMg ?? -1) \(drink.meal?.name ?? "-")")
        }
        for entry in try context.fetch(FetchDescriptor<SleepEntry>()) {
            rows.append("sleep \(entry.id) \(entry.start) \(entry.end) \(entry.asleepMinutes)")
        }
        for entry in try context.fetch(FetchDescriptor<ActivityEntry>()) {
            rows.append("activity \(entry.id) \(entry.start) \(entry.durationMinutes) \(entry.kindRaw)")
        }
        for entry in try context.fetch(FetchDescriptor<SunlightEntry>()) {
            rows.append("sunlight \(entry.id) \(entry.day) \(entry.minutes)")
        }
        for entry in try context.fetch(FetchDescriptor<StressEntry>()) {
            rows.append("stress \(entry.id) \(entry.day) \(entry.level)")
        }
        for entry in try context.fetch(FetchDescriptor<BodyMeasurement>()) {
            rows.append("body \(entry.id) \(entry.timestamp) \(entry.weightKg ?? -1)")
        }
        return rows.sorted()
    }

    func testLoadingAndLeavingLeavesRealStoresUntouched() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func openReal() throws -> ModelContainer {
            try WellbeingContainerFactory.make(
                mealsURL: directory.appendingPathComponent("meals.store"),
                wellbeingURL: directory.appendingPathComponent("wellbeing.store"),
                mealsCloudKit: .none)
        }

        let real = try openReal()
        let context = real.mainContext
        let meal = Meal(name: "Mine", photoData: Data([1, 2, 3]))
        context.insert(meal)
        let food = FoodItem(name: "Bread", weight: 50, nutrition: .zero)
        let drink = Drink(name: "Tea", volume: 200, nutrition: .zero, isAlcoholic: false, caffeineMg: 40)
        context.insert(food)
        context.insert(drink)
        food.meal = meal
        drink.meal = meal
        let now = Date()
        context.insert(SleepEntry(start: now.addingTimeInterval(-28800), end: now, asleepMinutes: 450))
        context.insert(ActivityEntry(kind: .run, start: now, durationMinutes: 30))
        context.insert(SunlightEntry(day: now, minutes: 40))
        context.insert(StressEntry(day: now, level: 2))
        context.insert(BodyMeasurement(kind: .weight, timestamp: now, weightKg: 70))
        try context.save()
        let before = try snapshot(real)
        XCTAssertEqual(before.count, 8)

        let session = ScenarioSession()
        XCTAssertTrue(session.activeContainer(real: real) === real)
        try load(session, builtIn("late-caffeine"))
        let lab = session.activeContainer(real: real)
        XCTAssertFalse(lab === real)
        lab.mainContext.insert(Meal(name: "Added in the Lab"))
        for stored in try lab.mainContext.fetch(FetchDescriptor<Meal>()).prefix(5) {
            lab.mainContext.delete(stored)
        }
        try lab.mainContext.save()
        try load(session, builtIn("two-causes"))
        session.leave()

        XCTAssertNil(session.loaded)
        XCTAssertTrue(session.activeContainer(real: real) === real)
        XCTAssertEqual(try snapshot(openReal()), before)
    }

    func testInvalidImportIsRejected() throws {
        let good = try builtIn("late-caffeine")
        let json = try XCTUnwrap(String(data: good.encoded(), encoding: .utf8))
        func altered(_ change: (inout Scenario) -> Void) throws -> Data {
            var scenario = good
            change(&scenario)
            return try scenario.encoded()
        }
        let bad: [(String, Data)] = [
            ("garbage", Data("not json".utf8)),
            ("unknown factor", Data(json.replacingOccurrences(of: "lateCaffeine", with: "moonPhase").utf8)),
            ("days", try altered { $0.days = 0 }),
            ("missingShare", try altered { $0.missingShare = 2 }),
            ("time zone", try altered { $0.timeZone = "Mars/Olympus" }),
            ("time", try altered { $0.habits.bedtime = "25:00" }),
            ("date", try altered { $0.endDate = "2026-02-30" }),
            ("travel", try altered { $0.travel = [TravelLeg(fromDay: 80, toDay: 90, timeZone: "UTC")] }),
            ("too large", Data((json + String(repeating: " ", count: Scenario.maxImportBytes)).utf8))
        ]
        for (label, data) in bad {
            XCTAssertThrowsError(try Scenario.decode(data), label)
        }

        let session = ScenarioSession()
        try load(session, builtIn("new-user"))
        let loaded = try XCTUnwrap(session.loaded?.id)
        var invalid = good
        invalid.days = 0
        XCTAssertThrowsError(try load(session, invalid))
        XCTAssertEqual(session.loaded?.id, loaded)
    }
}
#endif
