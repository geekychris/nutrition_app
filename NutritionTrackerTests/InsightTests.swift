import XCTest
import SwiftData

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// A moment in June 2026 (UTC); days outside 1...30 roll into the neighbouring months.
private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, calendar: Calendar = utc) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
}

private let today = at(30)

/// The day `ago` days before `today`.
private func makeDay(_ ago: Int, _ change: (inout DayRecord) -> Void = { _ in }) -> DayRecord {
    var record = DayRecord(day: at(30 - ago))
    change(&record)
    return record
}

private func analyse(_ days: [DayRecord], periodDays: Int = 90) -> InsightReport {
    InsightEngine.analyse(days, periodDays: periodDays, today: today, calendar: utc)
}

/// `with` days with alcohol and `without` days without, each with a night.
private func alcoholDays(with: Int, without: Int, sleepWith: Double = 380, sleepWithout: Double = 440) -> [DayRecord] {
    (0..<(with + without)).map { index in
        makeDay(index + 1) {
            $0.alcoholCount = index < with ? 1 : 0
            $0.sleepMinutes = index < with ? sleepWith : sleepWithout
        }
    }
}

private func coffee(_ time: Date, mg: Double? = 95) -> DrinkEvent {
    DrinkEvent(name: "Coffee", time: time, caffeineMg: mg, isAlcoholic: false)
}

private func night(_ start: Date, minutes: Int = 420, quality: Int? = 3) -> SleepSpan {
    SleepSpan(start: start, end: start.addingTimeInterval(Double(minutes + 20) * 60),
              asleepMinutes: minutes, quality: quality)
}

private func byDay(_ input: InsightInput, _ calendar: Calendar = utc) -> [Date: DayRecord] {
    Dictionary(uniqueKeysWithValues: InsightDays.build(input, calendar: calendar).map { ($0.day, $0) })
}

final class InsightDayTests: XCTestCase {
    func testNightAnchoredDayMatching() {
        for bedtime in [at(10, 23), at(11, 0, 30)] {
            let input = InsightInput(
                meals: [MealEvent(time: at(11, 0, 10), foodCalories: nil, drinks: [coffee(at(11, 0, 10))])],
                sleeps: [night(bedtime, minutes: 400, quality: 4)],
                stress: [DayStress(day: at(10), level: 2), DayStress(day: at(11), level: 5)])
            let days = byDay(input)
            let factorDay = days[at(10)]
            XCTAssertEqual(factorDay?.sleepMinutes, 400)
            XCTAssertEqual(factorDay?.sleepQuality, 4)
            XCTAssertEqual(factorDay?.stress, 2)
            XCTAssertEqual(factorDay?.nextStress, 5)
            XCTAssertNil(days[at(11)]?.sleepMinutes)
            if bedtime == at(11, 0, 30) {
                XCTAssertEqual(factorDay?.lastCaffeineMinute, 1450)
                XCTAssertEqual(factorDay?.lateCaffeine, true)
                XCTAssertEqual(factorDay?.bedtimeMinute, 1470)
            }
        }
    }

    func testEventAssignmentWithoutSleepAndNaps() {
        let noSleep = byDay(InsightInput(meals: [
            MealEvent(time: at(11, 2), foodCalories: nil, drinks: [coffee(at(11, 2))]),
            MealEvent(time: at(11, 5), foodCalories: nil, drinks: [coffee(at(11, 5))])
        ]))
        XCTAssertEqual(noSleep[at(10)]?.caffeineTotal, 95)
        XCTAssertEqual(noSleep[at(11)]?.caffeineTotal, 95)

        let input = InsightInput(
            meals: [MealEvent(time: at(10, 15), foodCalories: nil, drinks: [coffee(at(10, 15))])],
            sleeps: [night(at(10, 13), minutes: 40),          // a nap
                     night(at(10, 22), minutes: 200),         // two sleeps of the same day:
                     night(at(11, 3), minutes: 300)])         // the longer one wins
        let days = byDay(input)
        XCTAssertEqual(days[at(10)]?.sleepMinutes, 300)
        XCTAssertEqual(days.values.compactMap(\.sleepMinutes).count, 1)
        XCTAssertEqual(days.values.compactMap(\.caffeineTotal).reduce(0, +), 95, "counted exactly once")
    }

    func testMissingIsNeverZero() {
        let empty = byDay(InsightInput(stress: [DayStress(day: at(10), level: 3)]))[at(10)]
        XCTAssertNil(empty?.caffeineTotal)
        XCTAssertNil(empty?.lateCaffeine)
        XCTAssertNil(empty?.alcoholCount)
        XCTAssertNil(empty?.lastMealMinute)
        XCTAssertNil(empty?.lastMealCalories)
        XCTAssertNil(empty?.activeMinutes)
        XCTAssertNil(empty?.sunlight)
        XCTAssertNil(empty?.sleepMinutes)

        let food = byDay(InsightInput(meals: [MealEvent(time: at(10, 12), foodCalories: 500)]))[at(10)]
        XCTAssertEqual(food?.caffeineTotal, 0)
        XCTAssertEqual(food?.lateCaffeine, false)
        XCTAssertEqual(food?.alcoholCount, 0)
        XCTAssertNil(food?.stress)

        let beer = DrinkEvent(name: "Beer", time: at(10, 20), caffeineMg: 0, isAlcoholic: true)
        let unknown = byDay(InsightInput(meals: [
            MealEvent(time: at(10, 16), foodCalories: nil, drinks: [coffee(at(10, 16), mg: nil), coffee(at(10, 17)), beer])
        ]))[at(10)]
        XCTAssertNil(unknown?.caffeineTotal)
        XCTAssertNil(unknown?.lateCaffeine)
        XCTAssertNil(unknown?.lastCaffeineMinute)
        XCTAssertEqual(unknown?.unknownCaffeine, true)
        XCTAssertEqual(unknown?.alcoholCount, 1)
        XCTAssertNil(unknown?.lastMealMinute, "a drink on its own is not a meal")

        let photo = byDay(InsightInput(meals: [
            MealEvent(time: at(10, 12), foodCalories: 500),
            MealEvent(time: at(10, 21), foodCalories: nil)
        ]))[at(10)]
        XCTAssertEqual(photo?.lastMealMinute, 21 * 60)
        XCTAssertNil(photo?.lastMealCalories)

        let photoOnly = byDay(InsightInput(meals: [MealEvent(time: at(10, 12), foodCalories: nil)]))[at(10)]
        XCTAssertNil(photoOnly?.caffeineTotal, "a photo is not a logged food or drink")
    }

    func testActivityBelongsToTheNightThatFollows() {
        for bedtime in [at(10, 23), at(11, 0, 30)] {
            let days = byDay(InsightInput(sleeps: [night(bedtime)],
                                          activities: [ActivitySpan(start: at(10, 17, 30), minutes: 40)]))
            XCTAssertEqual(days[at(10)]?.activeMinutes, 40)
            XCTAssertEqual(days[at(10)]?.sleepMinutes, 420)
        }
    }

    func testPendingActivityMarksOnlyExistingDays() {
        let days = byDay(InsightInput(sleeps: [night(at(10, 23))],
                                      pendingActivities: [at(10, 17), at(14, 17)]))
        XCTAssertEqual(days[at(10)]?.activityPending, true)
        XCTAssertNil(days[at(10)]?.activeMinutes)
        XCTAssertNil(days[at(14)], "a suggestion alone does not make a day")
    }

    func testMissingPreviousNightNeverGivesTimesBeforeTheDay() {
        // No sleep for the 9th: its late coffee and food must not move to the 10th.
        let days = byDay(InsightInput(
            meals: [MealEvent(time: at(9, 23, 50), foodCalories: 300, drinks: [coffee(at(9, 23, 50))])],
            sleeps: [night(at(10, 23, 45))]))
        XCTAssertEqual(days[at(9)]?.lastCaffeineMinute, 23 * 60 + 50)
        XCTAssertEqual(days[at(9)]?.lastMealMinute, 23 * 60 + 50)
        XCTAssertEqual(days[at(9)]?.lateCaffeine, true)
        XCTAssertEqual(days[at(10)]?.sleepMinutes, 420)
        XCTAssertNil(days[at(10)]?.lastMealMinute)
    }

    func testPhotoOnlyMealCountsAsALoggedMeal() {
        let input = InsightInput(meals: [MealEvent(time: at(10, 12), foodCalories: nil)])
        let report = InsightEngine.analyse(InsightDays.build(input, calendar: utc),
                                           periodDays: 30, today: today, calendar: utc)
        XCTAssertEqual(report.coverage.meals, 1)
    }

    @MainActor
    func testOnlyConfirmedAndEnabledEntries() throws {
        let container = try WellbeingContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let meal = Meal(name: "Lunch", timestamp: at(10, 12))
        context.insert(meal)
        let food = FoodItem(name: "Rice", weight: 100, nutrition: NutritionInfo(carbohydrates: 1, protein: 1, calories: 112))
        let drink = Drink(name: "Coffee", volume: 240, nutrition: .zero, isAlcoholic: false,
                          timestamp: at(10, 13), caffeineMg: 95)
        context.insert(food)
        context.insert(drink)
        food.meal = meal
        drink.meal = meal
        context.insert(SleepEntry(start: at(10, 23), end: at(11, 6), asleepMinutes: 400, quality: 4))
        context.insert(SleepEntry(start: at(11, 23), end: at(12, 6), asleepMinutes: 401, status: .suggested))
        context.insert(SleepEntry(start: at(12, 23), end: at(13, 6), asleepMinutes: 402, status: .dismissed))
        context.insert(ActivityEntry(kind: .run, start: at(10, 17), durationMinutes: 30))
        context.insert(ActivityEntry(kind: .run, start: at(11, 17), durationMinutes: 31, status: .suggested))
        context.insert(ActivityEntry(kind: .run, start: at(12, 17), durationMinutes: 32, status: .dismissed))
        context.insert(SunlightEntry(day: at(10), minutes: 20, calendar: utc))
        context.insert(SunlightEntry(day: at(10), minutes: 25, calendar: utc))
        context.insert(StressEntry(day: at(10), level: 2, calendar: utc))
        context.insert(StressEntry(day: at(10), level: 5, calendar: utc))
        try context.save()

        let input = try InsightLoader.load(container: container, disabled: [], calendar: utc)
        XCTAssertEqual(input.meals, [MealEvent(time: at(10, 12), foodCalories: 112, drinks: [coffee(at(10, 13))])])
        XCTAssertEqual(input.sleeps, [SleepSpan(start: at(10, 23), end: at(11, 6), asleepMinutes: 400, quality: 4)])
        XCTAssertEqual(input.activities, [ActivitySpan(start: at(10, 17), minutes: 30)])
        XCTAssertEqual(input.pendingActivities, [at(11, 17)])
        XCTAssertEqual(input.sunlight, [DaySunlight(day: at(10), minutes: 45)])
        XCTAssertEqual(input.stress, [DayStress(day: at(10), level: 3.5)])

        let limited = try InsightLoader.load(container: container, disabled: [.sleep, .stress], calendar: utc)
        XCTAssertTrue(limited.sleeps.isEmpty)
        XCTAssertTrue(limited.stress.isEmpty)
        XCTAssertEqual(limited.activities.count, 1)
        XCTAssertEqual(limited.pendingActivities, [at(11, 17)])

        let noActivity = try InsightLoader.load(container: container, disabled: [.activity], calendar: utc)
        XCTAssertTrue(noActivity.activities.isEmpty)
        XCTAssertTrue(noActivity.pendingActivities.isEmpty)
    }
}

final class InsightEngineTests: XCTestCase {
    func testSampleThresholds() {
        XCTAssertTrue(analyse(alcoholDays(with: 6, without: 7)).findings.isEmpty)
        XCTAssertEqual(analyse(alcoholDays(with: 7, without: 7)).findings.map(\.factor), [.alcohol])
        XCTAssertTrue(analyse(alcoholDays(with: 4, without: 12)).findings.isEmpty)
        let five = analyse(alcoholDays(with: 5, without: 11))
        XCTAssertEqual(five.status, .patterns)
        XCTAssertEqual(five.findings.first?.withCount, 5)
        XCTAssertEqual(five.findings.first?.withoutCount, 11)
        XCTAssertEqual(five.findings.first?.difference, -60)

        XCTAssertEqual(analyse(alcoholDays(with: 3, without: 3)).status, .needsNights(8))
        XCTAssertEqual(analyse(alcoholDays(with: 0, without: 20)).status, .needsVariety)
        XCTAssertEqual(analyse(alcoholDays(with: 10, without: 10, sleepWith: 440)).status, .noPatterns)
    }

    func testEffectSizeThresholds() {
        XCTAssertTrue(analyse(alcoholDays(with: 10, without: 10, sleepWith: 411)).findings.isEmpty)
        XCTAssertEqual(analyse(alcoholDays(with: 10, without: 10, sleepWith: 410)).findings.count, 1)

        func ratings(_ with: Double) -> [DayRecord] {
            alcoholDays(with: 10, without: 10).map { day in
                var day = day
                day.sleepMinutes = nil
                day.sleepQuality = day.alcoholCount == 1 ? with : 3
                return day
            }
        }
        XCTAssertTrue(analyse(ratings(2.6)).findings.isEmpty)
        XCTAssertEqual(analyse(ratings(2.5)).findings.map(\.outcome), [.sleepQuality])
    }

    func testPermutationAndCorrection() {
        // The same 40-minute difference, clean and buried in noise.
        XCTAssertFalse(analyse(alcoholDays(with: 10, without: 10, sleepWith: 400)).findings.isEmpty)
        let noisy = alcoholDays(with: 10, without: 10).enumerated().map { index, day in
            var day = day
            day.sleepMinutes = (day.alcoholCount == 1 ? 400 : 440) + (index % 2 == 0 ? -200 : 200)
            return day
        }
        XCTAssertTrue(analyse(noisy).findings.isEmpty)

        // p is about 0.02: enough for one comparison, not for one of many.
        let first: [Double] = [1, 1, 1, 1, 1, 1, 1, 1, 0, 0]
        let second: [Double] = [1, 1, 0, 0, 0, 0, 0, 0, 0, 0]
        XCTAssertTrue(InsightEngine.permutationPasses(first, second, comparisons: 1, seed: 1))
        XCTAssertFalse(InsightEngine.permutationPasses(first, second, comparisons: 26, seed: 1))

        let days = alcoholDays(with: 9, without: 17, sleepWith: 400)
        XCTAssertEqual(analyse(days), analyse(days))
    }

    func testMedianSplit() {
        func caffeine(_ amounts: [Double]) -> [DayRecord] {
            amounts.enumerated().map { index, value in
                makeDay(index + 1) {
                    $0.caffeineTotal = value
                    $0.sleepMinutes = value >= 30 || value > 10.5 && value < 30 ? 460 : 400
                }
            }
        }
        let above = analyse(caffeine((1...20).map(Double.init))).findings.first
        XCTAssertEqual(above?.splitValue, 10.5)
        XCTAssertEqual(above?.splitInclusive, false)
        XCTAssertEqual(above?.withCount, 10)

        let tied = analyse(caffeine(Array(repeating: 10, count: 10) + Array(repeating: 30, count: 12))).findings.first
        XCTAssertEqual(tied?.splitValue, 30)
        XCTAssertEqual(tied?.splitInclusive, true)
        XCTAssertEqual(tied?.withCount, 12)
        XCTAssertEqual(tied?.withoutCount, 10)
    }

    /// One night per value, the newest first; longer after a day `isHigh` picks.
    private func nights(_ factor: WritableKeyPath<DayRecord, Double?>, _ values: [Double?],
                        longerWhen isHigh: (Double) -> Bool) -> [DayRecord] {
        values.enumerated().map { index, value in
            makeDay(index + 1) {
                $0[keyPath: factor] = value
                $0.sleepMinutes = value.map(isHigh) == true ? 460 : 400
            }
        }
    }

    func testActivitySplitsAtThirtyMinutes() {
        let minutes = Array(repeating: 10.0, count: 8) + Array(repeating: 30, count: 6)
            + Array(repeating: 60, count: 16)
        let finding = analyse(nights(\.activeMinutes, minutes) { $0 >= 30 }).findings.first
        XCTAssertEqual(finding?.factor, .activeMinutes)
        XCTAssertEqual(finding?.splitValue, 30)
        XCTAssertEqual(finding?.splitInclusive, true)
        XCTAssertEqual(finding?.withCount, 22)
        XCTAssertEqual(finding?.withoutCount, 8)
    }

    func testSunlightSplitsAtThirtyMinutes() {
        var minutes: [Double?] = (0..<28).map { [0, 15, 30, 60][$0 % 4] }
        minutes.append(nil)
        let finding = analyse(nights(\.sunlight, minutes) { $0 >= 30 }).findings.first
        XCTAssertEqual(finding?.factor, .sunlight)
        XCTAssertEqual(finding?.splitValue, 30)
        XCTAssertEqual(finding?.splitInclusive, true)
        func days(_ wanted: [Double]) -> Set<Date> {
            Set(minutes.indices.filter { minutes[$0].map(wanted.contains) == true }.map { at(29 - $0) })
        }
        XCTAssertEqual(Set(finding?.withDays ?? []), days([30, 60]))
        XCTAssertEqual(Set(finding?.withoutDays ?? []), days([0, 15]))
    }

    func testFixedSplitFallsBackToMedian() {
        for factor in [\DayRecord.activeMinutes, \DayRecord.sunlight] {
            func split(_ values: [Double]) -> Finding? {
                analyse(nights(factor, values) { $0 > 40 }).findings.first
            }
            let allAbove = split((31...50).map(Double.init))
            XCTAssertEqual(allAbove?.splitValue, 40.5)
            XCTAssertEqual(allAbove?.splitInclusive, false)

            let high = (41...56).map(Double.init)
            // Four days under 30 are too few for the fixed split: the median of the twenty.
            let four = analyse(nights(factor, Array(repeating: 10, count: 4) + high) { $0 > 46.5 }).findings.first
            XCTAssertEqual(four?.splitValue, 46.5)
            let five = split(Array(repeating: 10, count: 5) + high)
            XCTAssertEqual(five?.splitValue, 30)
            XCTAssertEqual(five?.splitInclusive, true)
        }
    }

    /// A night every day of the last `count`, 45 minutes of activity on every third day
    /// and longer sleep after it.
    private func activityLog(_ count: Int = 30) -> [DayRecord] {
        (1...count).map { ago in
            makeDay(ago) {
                $0.activeMinutes = ago % 3 == 0 ? 45 : nil
                $0.sleepMinutes = ago % 3 == 0 ? 460 : 400
            }
        }
    }

    func testDaysWithoutActivityCountAsInactive() {
        // The oldest day (30 back) has an entry, so every gap is within a week of one.
        let report = analyse(activityLog())
        let finding = report.findings.first
        XCTAssertEqual(finding?.factor, .activeMinutes)
        XCTAssertEqual(finding?.withCount, 10)
        XCTAssertEqual(finding?.withoutCount, 20)
        XCTAssertEqual(finding?.withoutDays.contains(at(29)), true)
        XCTAssertEqual(report.coverage.activity, 10)
        XCTAssertEqual(report.coverage.restDays, 20)
    }

    func testRestDayLookBackIsBounded() {
        func nightsFrom(_ ago: ClosedRange<Int>, activeOn: Set<Int>) -> InsightReport {
            analyse(ago.map { ago in
                makeDay(ago) {
                    $0.activeMinutes = activeOn.contains(ago) ? 45 : nil
                    $0.sleepMinutes = 420
                }
            }, periodDays: 30)
        }
        // Nothing before the first entry; after the last one (20 back), days 19...13.
        XCTAssertEqual(nightsFrom(1...30, activeOn: [20]).coverage.restDays, 7)
        XCTAssertEqual(nightsFrom(12...20, activeOn: [20]).coverage.restDays, 7)
        XCTAssertEqual(nightsFrom(13...20, activeOn: [20]).coverage.restDays, 7)
        XCTAssertEqual(nightsFrom(14...20, activeOn: [20]).coverage.restDays, 6)
        // An entry just before the period reaches the period's first day.
        let before = nightsFrom(30...31, activeOn: [31])
        XCTAssertEqual(before.coverage.restDays, 1)
        XCTAssertEqual(before.coverage.activity, 0)

        let none = analyse(alcoholDays(with: 10, without: 14))
        XCTAssertEqual(none.coverage.restDays, 0)
        XCTAssertFalse(none.findings.contains { $0.factor == .activeMinutes })

        // Missing sunlight is never filled.
        let sunlight = analyse(nights(\.sunlight, (1...30).map { $0 % 3 == 0 ? 45 : nil }) { _ in true })
        XCTAssertEqual(sunlight.coverage.sunlight, 10)
        XCTAssertFalse(sunlight.findings.contains { $0.factor == .sunlight })
    }

    func testPendingActivityDayStaysUnknown() {
        var log = activityLog()
        XCTAssertNil(log[0].activeMinutes)
        log[0].activityPending = true
        let report = analyse(log)
        XCTAssertEqual(report.coverage.restDays, 19)
        let finding = report.findings.first
        XCTAssertEqual(finding?.withoutCount, 19)
        XCTAssertEqual(finding?.withDays.contains(log[0].day), false)
        XCTAssertEqual(finding?.withoutDays.contains(log[0].day), false)
    }

    func testRankingCapAndCompanions() {
        // Four factors that are independent of each other, each moving both outcomes.
        let many = (0..<64).map { index in
            makeDay(index + 1) {
                let bits = (0..<4).map { Double((index >> $0) & 1) }
                $0.alcoholCount = Int(bits[0])
                $0.lateCaffeine = bits[1] == 1
                $0.activeMinutes = 10 + 40 * bits[2]
                $0.sunlight = 10 + 80 * bits[3]
                $0.sleepMinutes = 300 + 40 * bits[0] + 60 * bits[1] + 80 * bits[2] + 100 * bits[3]
                $0.sleepQuality = 1 + 0.6 * bits[0] + 0.8 * bits[1] + bits[2] + 1.2 * bits[3]
            }
        }
        let findings = analyse(many).findings
        XCTAssertEqual(findings.count, 5)
        let strengths = findings.map { abs($0.difference) / $0.outcome.meaningfulDifference }
        XCTAssertEqual(strengths, strengths.sorted(by: >))
        XCTAssertEqual(findings.first?.factor, .sunlight)

        // Alcohol always comes with a big meal and never with activity.
        let together = alcoholDays(with: 10, without: 14).map { day in
            var day = day
            let drank = day.alcoholCount == 1
            day.lastMealCalories = drank ? 900 : 400
            day.activeMinutes = drank ? 10 : 50
            return day
        }
        let merged = analyse(together).findings
        XCTAssertEqual(merged.map(\.factor), [.alcohol])
        XCTAssertEqual(merged.first?.companions, [Companion(factor: .lastMealSize, inverse: false),
                                                  Companion(factor: .activeMinutes, inverse: true)])

        let stressed = (0..<20).map { index in
            makeDay(index + 1) {
                $0.stress = index < 10 ? 5 : 1
                $0.nextStress = index < 10 ? 5 : 1
            }
        }
        XCTAssertTrue(analyse(stressed).findings.isEmpty)
    }

    func testPeriodWindow() {
        let recent = alcoholDays(with: 10, without: 14)
        for period in [30, 90] {
            var outside = recent
            outside += (1...20).map { extra in
                makeDay(period + extra) { $0.alcoholCount = 1; $0.sleepMinutes = 900 }
            }
            outside.append(makeDay(0) { $0.alcoholCount = 1; $0.sleepMinutes = 900 })
            XCTAssertEqual(analyse(outside, periodDays: period), analyse(recent, periodDays: period))
        }
    }

    func testTwoYearsUnderOneSecond() throws {
        var scenario = try XCTUnwrap(ScenarioCatalog.load(from: Bundle(for: InsightEngineTests.self))
            .first { $0.id == "two-causes" })
        scenario.days = 730
        let data = ScenarioGenerator.generate(scenario, endDay: LocalDay(year: 2026, month: 6, day: 30),
                                              timeZone: utc.timeZone)
        var input = InsightInput()
        input.meals = data.meals.map { meal in
            MealEvent(time: meal.time,
                      foodCalories: meal.foods.isEmpty ? nil : meal.foods.reduce(0) { $0 + $1.calories },
                      drinks: meal.drinks.map {
                          DrinkEvent(name: $0.name, time: $0.time, caffeineMg: $0.caffeineMg, isAlcoholic: $0.isAlcoholic)
                      })
        }
        input.sleeps = data.sleeps.map {
            SleepSpan(start: $0.start, end: $0.end, asleepMinutes: $0.asleepMinutes, quality: $0.quality)
        }
        input.activities = data.activities.map { ActivitySpan(start: $0.start, minutes: $0.durationMinutes) }
        input.sunlight = data.sunlight.map { DaySunlight(day: $0.day.date(in: utc.timeZone), minutes: $0.minutes) }
        input.stress = data.stress.map { DayStress(day: $0.day.date(in: utc.timeZone), level: Double($0.level)) }

        let done = expectation(description: "analysed")
        DispatchQueue.global(qos: .userInitiated).async { [input] in
            XCTAssertFalse(Thread.isMainThread)
            for period in [90, 730] {
                let start = Date()
                let days = InsightDays.build(input, calendar: utc)
                let report = InsightEngine.analyse(days, periodDays: period, today: today, calendar: utc)
                let seconds = Date().timeIntervalSince(start)
                print("Insights over \(period) days: \(seconds) s")
                XCTAssertLessThan(seconds, 1.0)
                XCTAssertFalse(report.findings.isEmpty)
                XCTAssertEqual(report.coverage.sleep, period)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
    }
}

final class DayComparisonTests: XCTestCase {
    private func typical(_ ago: Int) -> DayRecord {
        makeDay(ago) {
            $0.caffeineTotal = 95
            $0.lastCaffeineMinute = 14 * 60
            $0.alcoholCount = 0
            $0.lastMealMinute = 19 * 60
            $0.lastMealCalories = 500
            $0.activeMinutes = 40
            $0.stress = 2
        }
    }

    private func compare(_ days: [DayRecord]) -> DayComparisonResult {
        DayComparison.compare(day: at(29), days: days, calendar: utc)
    }

    func testDayComparison() {
        let earlier = (2...29).map { typical($0) }
        // The day itself, and day 29 back, do not count towards the typical day.
        let outside = makeDay(30) { $0.alcoholCount = 9; $0.sunlight = 500 }
        var day = typical(1)
        day.lastCaffeineMinute = 21 * 60 + 10
        day.lastCaffeineName = "Coke"
        day.alcoholCount = 2
        day.lastAlcoholName = "Red Wine"
        day.lastAlcoholMinute = 22 * 60
        day.lastMealCalories = 900
        day.lastMealMinute = 20 * 60 + 29   // 89 minutes: below the threshold
        day.activeMinutes = 21              // 19 fewer: below the threshold
        day.sunlight = 0                    // no history of sunlight: never compared
        day.stress = nil

        guard case .differences(let found) = compare(earlier + [day, outside]) else {
            return XCTFail("expected differences")
        }
        XCTAssertEqual(found.map(\.factor), [.lateCaffeine, .alcohol, .lastMealSize])
        XCTAssertEqual(found.first?.typical, Double(14 * 60))
        XCTAssertEqual(found.first?.drinkName, "Coke")

        XCTAssertEqual(compare(earlier + [typical(1)]), .nothingStoodOut)
        XCTAssertEqual(compare(earlier), .nothingLogged)
        XCTAssertEqual(compare(Array(earlier.prefix(6)) + [day]), .notEnoughHistory)

        // Calories need both 200 kcal and 35% more.
        var meal = typical(1)
        meal.lastMealCalories = 699
        XCTAssertEqual(compare(earlier + [meal]), .nothingStoodOut)
        meal.lastMealCalories = 700
        guard case .differences = compare(earlier + [meal]) else { return XCTFail("700 is 40% more") }
    }

    func testUnfinishedDayListsOnlyWhatCannotBeUndone() {
        let earlier = (2...29).map { typical($0) }
        func unfinished(_ day: DayRecord) -> DayComparisonResult {
            DayComparison.compare(day: at(29), days: earlier + [day], calendar: utc, inProgress: true)
        }

        // Only breakfast so far: nothing that has yet to happen is a difference.
        let breakfast = makeDay(1) {
            $0.caffeineTotal = 0
            $0.lastCaffeineMinute = 8 * 60
            $0.alcoholCount = 0
            $0.lastMealMinute = 8 * 60
            $0.lastMealCalories = 100
            $0.activeMinutes = 0
        }
        XCTAssertEqual(unfinished(breakfast), .nothingStoodOut)

        // A big breakfast is not yet the last meal.
        var big = breakfast
        big.lastMealCalories = 1500
        XCTAssertEqual(unfinished(big), .nothingStoodOut)

        var day = breakfast
        day.lastCaffeineMinute = 21 * 60
        day.alcoholCount = 2
        day.stress = 4
        guard case .differences(let found) = unfinished(day) else { return XCTFail("expected differences") }
        XCTAssertEqual(found.map(\.factor), [.lateCaffeine, .alcohol, .stress])

        // Stress is how the day is now, so lower counts too.
        var calm = breakfast
        calm.stress = 1
        guard case .differences(let lower) = unfinished(calm) else { return XCTFail("expected lower stress") }
        XCTAssertEqual(lower.map(\.factor), [.stress])
    }

    func testDayIsInProgressUntilFiveTheNextMorning() {
        func inProgress(_ day: Int, now: Date) -> Bool {
            DayComparison.isInProgress(day: at(day), now: now, calendar: utc)
        }
        XCTAssertTrue(inProgress(10, now: at(10, 12)))
        XCTAssertTrue(inProgress(10, now: at(11, 4, 59)))
        XCTAssertFalse(inProgress(10, now: at(11, 5)))
        XCTAssertFalse(inProgress(9, now: at(10, 12)))
    }
}

final class InsightTextTests: XCTestCase {
    private let text = InsightText(locale: Locale(identifier: "en_US"), calendar: utc)

    private func finding(_ factor: InsightFactor, _ outcome: InsightOutcome, _ difference: Double,
                         split: Double? = nil, companions: [Companion] = []) -> Finding {
        Finding(factor: factor, outcome: outcome, difference: difference,
                withDays: Array(repeating: today, count: 9), withoutDays: Array(repeating: today, count: 17),
                splitValue: split, companions: companions)
    }

    func testTwentyFourHourClockTimes() {
        for identifier in ["en_GB", "en_US@hours=h23", "de_DE"] {
            let text = InsightText(locale: Locale(identifier: identifier), calendar: utc)
            let card = text.detail(finding(.lateCaffeine, .sleepMinutes, -40))
            XCTAssertTrue(card.hasPrefix("On days with caffeine after 15:00,"), "\(identifier): \(card)")
            let line = text.line(Difference(factor: .lateCaffeine, value: Double(21 * 60 + 10),
                                            typical: Double(14 * 60), drinkName: "Coke", drinkMinute: 21 * 60 + 10))
            XCTAssertEqual(line, "Coke at 21:10; you usually have your last caffeine by 14:00.", identifier)
        }
    }

    func testDisplayText() {
        let sleep = finding(.lateCaffeine, .sleepMinutes, -40.2)
        XCTAssertEqual(text.title(sleep), "Late caffeine tends to go with shorter sleep")
        XCTAssertEqual(text.detail(sleep),
                       "On days with caffeine after 3 pm, you slept 40 minutes less on average (9 days vs 17).")

        let quality = finding(.alcohol, .sleepQuality, -0.8,
                              companions: [Companion(factor: .lateBedtime, inverse: false),
                                           Companion(factor: .activeMinutes, inverse: true)])
        XCTAssertEqual(text.detail(quality),
                       "On days with alcohol, your sleep quality was 0.8 points lower on average (out of 5) "
                       + "(9 days vs 17). Those days also tended to be days with a late bedtime, so these can't be "
                       + "told apart. Those days also tended to be days without more activity, so these can't be "
                       + "told apart.")

        let stress = finding(.activeMinutes, .stress, 0.6, split: 45)
        XCTAssertEqual(text.title(stress), "More activity tends to go with more stress the next day")
        XCTAssertEqual(text.detail(stress),
                       "On days with more than 45 active minutes, your stress the next day was 0.6 points higher "
                       + "on average (out of 5) (9 days vs 17).")

        let line = text.line(Difference(factor: .lateCaffeine, value: Double(21 * 60 + 10),
                                        typical: Double(14 * 60), drinkName: "Coke", drinkMinute: 21 * 60 + 10))
        XCTAssertEqual(line, "Coke at 9:10 pm; you usually have your last caffeine by 2 pm.")

        var fixed = finding(.activeMinutes, .sleepMinutes, 40, split: 30)
        fixed.splitInclusive = true
        XCTAssertTrue(text.detail(fixed).hasPrefix("On days with at least 30 active minutes, "))

        let report = InsightReport(periodDays: 30, findings: [], status: .needsNights(6), coverage: Coverage())
        func restLines(_ restDays: Int) -> [String] {
            var with = report
            with.coverage.restDays = restDays
            return Array(text.coverage(with).dropFirst(text.coverage(report).count))
        }
        XCTAssertEqual(text.coverage(report).count, 5)
        XCTAssertEqual(restLines(0), [])
        XCTAssertEqual(restLines(1), ["1 day with no activity recorded is compared as a day without activity"])
        XCTAssertEqual(restLines(3), ["3 days with no activity recorded are compared as days without activity"])
        XCTAssertEqual(text.status(report), "6 more nights to go")
        var one = report
        one.status = .needsNights(1)
        XCTAssertEqual(text.status(one), "1 more night to go")

        var all: [String] = [line]
        for factor in InsightFactor.allCases {
            for outcome in InsightOutcome.allCases {
                for difference in [-40.0, 40] {
                    let card = finding(factor, outcome, difference, split: 2,
                                       companions: InsightFactor.allCases.map { Companion(factor: $0, inverse: false) })
                    all += [text.title(card), text.detail(card)]
                }
            }
            all.append(text.line(Difference(factor: factor, value: 3, typical: 1)))
        }
        for string in all {
            for banned in ["cause", "because", "leads to", "due to"] {
                XCTAssertFalse(string.lowercased().contains(banned), string)
            }
        }
    }
}
