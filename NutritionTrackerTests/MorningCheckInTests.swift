import XCTest
import SwiftData

// Like NutritionTrackerTests.swift, the sources under test are compiled into the bundle.

@MainActor
final class MorningCheckInTests: XCTestCase {
    private struct SaveFailed: Error {}

    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: MorningCheckInSettings!
    private var wellbeing: WellbeingSettings!
    private var clock = Date()
    /// Saves that still succeed before one fails; nil never fails.
    private var savesBeforeFailure: Int?

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// The morning being checked in; "yesterday" is the 9th.
    private let today = 40

    override func setUp() async throws {
        container = try WellbeingContainerFactory.make(inMemory: true)
        context = ModelContext(container)
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        settings = MorningCheckInSettings(defaults: defaults)
        wellbeing = WellbeingSettings(defaults: defaults)
        clock = date(today, 8)
        savesBeforeFailure = nil
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    /// Day 1 is 1 March 2026; larger numbers run on into April.
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func makeModel() -> MorningCheckInViewModel {
        let model = MorningCheckInViewModel(
            settings: settings, wellbeing: wellbeing, calendar: calendar, now: { self.clock },
            save: { context in
                if let left = self.savesBeforeFailure {
                    guard left > 0 else { throw SaveFailed() }
                    self.savesBeforeFailure = left - 1
                }
                try context.save()
            })
        model.reload(context: context)
        return model
    }

    /// Reads through a second context, so only saved values are seen.
    private func stored<E: PersistentModel>(_ type: E.Type) throws -> [E] {
        try ModelContext(container).fetch(FetchDescriptor<E>())
    }

    private func counts() throws -> [Int] {
        [try stored(Meal.self).count, try stored(Drink.self).count, try stored(FoodItem.self).count,
         try stored(ActivityEntry.self).count, try stored(StressEntry.self).count,
         try stored(SleepEntry.self).count]
    }

    private func addDrink(_ name: String = "Coffee", at time: Date, volume: Double = 200,
                          caffeine: Double? = 80, alcoholic: Bool = false) throws {
        let meal = Meal(name: name, timestamp: time)
        let drink = Drink(name: name, volume: volume,
                          nutrition: NutritionInfo(carbohydrates: 4, protein: 2, calories: 40),
                          isAlcoholic: alcoholic, timestamp: time, caffeineMg: caffeine)
        context.insert(meal)
        context.insert(drink)
        drink.meal = meal
        try context.save()
    }

    private func addMeal(_ name: String = "Supper", at time: Date, weight: Double = 150,
                         photoOnly: Bool = false) throws {
        let meal = Meal(name: name, timestamp: time, photoData: photoOnly ? Data([1]) : nil)
        context.insert(meal)
        if !photoOnly {
            let food = FoodItem(name: "Toast", weight: weight,
                                nutrition: NutritionInfo(carbohydrates: 30, protein: 6, calories: 180),
                                timestamp: time)
            context.insert(food)
            food.meal = meal
        }
        try context.save()
    }

    private func addActivity(_ kind: ActivityKind = .walk, at time: Date, minutes: Int = 30,
                             status: EntryStatus = .confirmed) throws {
        context.insert(ActivityEntry(kind: kind, start: time, durationMinutes: minutes, status: status))
        try context.save()
    }

    private func addStress(day: Int, level: Int, status: EntryStatus = .confirmed,
                           source: WellbeingSource = .manual) throws {
        context.insert(StressEntry(day: date(day), level: level, source: source, status: status,
                                   calendar: calendar))
        try context.save()
    }

    @discardableResult
    private func addNight(start: Date? = nil, end: Date? = nil, status: EntryStatus = .suggested,
                          source: WellbeingSource = .appleHealth, quality: Int? = nil) throws -> SleepEntry {
        let start = start ?? date(today - 1, 23)
        let end = end ?? date(today, 6)
        let entry = SleepEntry(start: start, end: end,
                               asleepMinutes: SleepRules.elapsedMinutes(start: start, end: end),
                               quality: quality, source: source, status: status)
        context.insert(entry)
        try context.save()
        return entry
    }

    /// Days that count as history: the 2nd day before today backwards.
    private func historyDays(_ count: Int) -> [Int] {
        (0..<count).map { today - 2 - $0 }
    }

    /// Every chip on four days.
    private func addEverything() throws {
        for day in historyDays(4) {
            try addDrink(at: date(day, 16))
            try addDrink("Beer", at: date(day, 20), volume: 330, caffeine: 0, alcoholic: true)
            try addMeal(at: date(day, 22))
            try addActivity(at: date(day, 18))
            try addStress(day: day, level: 4)
        }
    }

    private func chips(_ model: MorningCheckInViewModel) -> [MorningChip] {
        model.candidates.map(\.chip)
    }

    private func draft(_ chip: MorningChip, in model: MorningCheckInViewModel) throws -> MorningDraft {
        try XCTUnwrap(model.candidates.first { $0.chip == chip }).draft
    }

    // MARK: - When it shows

    func testShowsFromWakeUntilNoon() {
        for (time, shown) in [(date(today, 6, 59), false), (date(today, 7), true),
                              (date(today, 11, 59), true), (date(today, 12), false)] {
            clock = time
            XCTAssertEqual(makeModel().isShown, shown, "\(time)")
        }
    }

    func testShowsFromTheRecordedWake() throws {
        try addNight(end: date(today, 5, 30))
        clock = date(today, 5, 29)
        XCTAssertFalse(makeModel().isShown)
        clock = date(today, 5, 30)
        XCTAssertTrue(makeModel().isShown)
    }

    func testNothingToShowMeansNoCard() throws {
        try addNight(status: .confirmed, quality: 3)
        let model = makeModel()
        XCTAssertFalse(model.isShown)
        XCTAssertNil(settings.handledDay)
    }

    func testSwitchOffAndSkipLastTheDay() throws {
        try addEverything()
        XCTAssertTrue(settings.isEnabled)
        settings.setEnabled(false)
        XCTAssertFalse(makeModel().isShown)
        XCTAssertFalse(MorningCheckInSettings(defaults: defaults).isEnabled)
        settings.setEnabled(true)

        let before = try counts()
        let model = makeModel()
        model.toggle(.alcohol)
        model.skip()
        XCTAssertFalse(model.isShown)
        clock = date(today, 11)
        settings = MorningCheckInSettings(defaults: defaults)
        XCTAssertFalse(makeModel().isShown)
        XCTAssertEqual(try counts(), before)
        clock = date(today + 1, 8)
        XCTAssertTrue(makeModel().isShown)
    }

    func testDoneMarksHandledForTheDay() {
        let model = makeModel()
        model.done(context: context)
        XCTAssertFalse(model.isShown)
        clock = date(today, 11)
        XCTAssertFalse(makeModel().isShown)
        clock = date(today + 1, 8)
        XCTAssertTrue(makeModel().isShown)
    }

    func testSleepOffAsksNoNight() throws {
        wellbeing.setEnabled(false, for: .sleep)
        let empty = makeModel()
        XCTAssertNil(empty.night)
        XCTAssertFalse(empty.isShown)

        try addEverything()
        let model = makeModel()
        XCTAssertNil(model.night)
        XCTAssertTrue(model.isShown)
        model.done(context: context)
        XCTAssertFalse(model.isShown)
        XCTAssertEqual(try stored(SleepEntry.self).count, 0)
    }

    // MARK: - Chips

    func testChipsNeedFourDaysAndNotYesterday() throws {
        for day in historyDays(3) { try addDrink(at: date(day, 16)) }
        // A second one on the same day does not make a fourth day, nor does one too old.
        try addDrink(at: date(today - 2, 17))
        try addDrink(at: date(today - 30, 16))
        XCTAssertEqual(chips(makeModel()), [])

        try addDrink(at: date(today - 29, 16))
        XCTAssertEqual(chips(makeModel()), [.lateCaffeine])

        try addDrink(at: date(today - 1, 16))
        XCTAssertEqual(chips(makeModel()), [])
    }

    func testChipDefinitions() throws {
        for day in historyDays(4) {
            try addDrink(at: date(day, 14, 59))
            try addMeal(at: date(day, 20, 59))
            try addStress(day: day, level: 3)
        }
        XCTAssertEqual(chips(makeModel()), [])

        for day in historyDays(4) {
            try addDrink(at: date(day, 15))
            try addMeal(at: date(day, 21))
        }
        XCTAssertEqual(chips(makeModel()), [.lateCaffeine, .lateMeal])
    }

    func testAfterMidnightBelongsToTheEveningBefore() throws {
        for day in historyDays(4) { try addMeal(at: date(day + 1, 0, 30)) }
        XCTAssertEqual(chips(makeModel()), [.lateMeal])
        try addMeal(at: date(today, 0, 30))
        XCTAssertEqual(chips(makeModel()), [])
    }

    func testChipOrderCapAndDisabledKinds() throws {
        try addEverything()
        try addStress(day: today - 10, level: 5)
        XCTAssertEqual(chips(makeModel()), [.stressfulDay, .lateCaffeine, .alcohol, .lateMeal, .exercise])
        XCTAssertLessThanOrEqual(makeModel().candidates.count, 5)

        wellbeing.setEnabled(false, for: .activity)
        wellbeing.setEnabled(false, for: .stress)
        XCTAssertEqual(chips(makeModel()), [.lateCaffeine, .alcohol, .lateMeal])
    }

    func testAlreadyLoggedVariants() throws {
        try addEverything()
        // An alcoholic drink with caffeine counts as late caffeine already logged.
        try addDrink("Irish coffee", at: date(today - 1, 17), alcoholic: true)
        try addMeal(at: date(today - 1, 22), photoOnly: true)
        try addActivity(at: date(today - 1, 9), status: .dismissed)
        try addStress(day: today - 1, level: 2, status: .suggested, source: .appleHealth)
        XCTAssertEqual(chips(makeModel()), [])
        XCTAssertEqual(try stored(StressEntry.self).filter { $0.status == .suggested }.count, 1)
    }

    func testSuggestedActivitySuppressesExercise() throws {
        for day in historyDays(4) { try addActivity(at: date(day, 18)) }
        try addActivity(at: date(today - 1, 18), status: .suggested)
        XCTAssertEqual(chips(makeModel()), [])
    }

    // MARK: - Usual values

    func testUsualValues() throws {
        for (day, minute) in zip(historyDays(4), [0, 10, 20, 30]) {
            try addDrink(at: date(day, 16, minute), volume: day == today - 2 ? 250 : 200,
                         caffeine: day == today - 2 ? nil : 80)
            // Unknown caffeine is not late caffeine, so this one needs its own day.
            try addDrink(at: date(day - 4, 16, 10))
            try addMeal(at: date(day, 21, 30), weight: day == today - 2 ? 175 : 100)
            try addActivity(.run, at: date(day, 18), minutes: 40)
            try addStress(day: day, level: day == today - 2 ? 5 : 4)
        }
        try addDrink("Cola", at: date(today - 6, 19))
        let model = makeModel()

        guard case .drink(let drink) = try draft(.lateCaffeine, in: model) else { return XCTFail() }
        XCTAssertEqual(drink.name, "Coffee")
        XCTAssertEqual(drink.volumeMl, 200)
        XCTAssertEqual(drink.caffeineMg, 80)
        XCTAssertEqual(drink.nutrition.calories, 40)
        XCTAssertEqual(drink.time, date(today - 1, 16, 10))

        guard case .meal(let meal) = try draft(.lateMeal, in: model) else { return XCTFail() }
        XCTAssertEqual(meal.name, "Supper")
        XCTAssertEqual(meal.foods.map(\.weight), [175])
        XCTAssertEqual(meal.time, date(today - 1, 21, 30))

        XCTAssertEqual(try draft(.exercise, in: model),
                       .activity(kind: .run, minutes: 40, time: date(today - 1, 18)))
        // Three 4s and one 5.
        XCTAssertEqual(try draft(.stressfulDay, in: model), .stress(level: 4))
    }

    func testUnknownCaffeineStaysUnknown() throws {
        for day in historyDays(4) { try addDrink("Wine", at: date(day, 20), caffeine: nil, alcoholic: true) }
        guard case .drink(var drink) = try draft(.alcohol, in: makeModel()) else { return XCTFail() }
        drink.volumeMl = 400
        XCTAssertNil(drink.caffeineMg)
    }

    func testAfterMidnightUsualTimeLandsTodayAndNeverAfterNow() throws {
        for day in historyDays(4) { try addDrink("Beer", at: date(day + 1, 1), caffeine: 0, alcoholic: true) }
        guard case .drink(let drink) = try draft(.alcohol, in: makeModel()) else { return XCTFail() }
        XCTAssertEqual(drink.time, date(today, 1))
        XCTAssertEqual(MorningCheckInRules.date(minute: 4 * 60, yesterday: date(today - 1),
                                                now: date(today, 2), calendar: calendar),
                       date(today, 2))
    }

    // MARK: - Done

    func testUntappedChipsSaveNothing() throws {
        try addEverything()
        var expected = try counts()
        let model = makeModel()
        XCTAssertFalse(model.candidates.isEmpty)
        model.done(context: context)
        expected[5] += 1  // the night only
        XCTAssertEqual(try counts(), expected)
    }

    func testDoneSavesTappedChipsWithAdjustments() throws {
        try addEverything()
        let before = try counts()
        let model = makeModel()
        for chip in MorningChip.allCases { model.toggle(chip) }
        model.toggle(.stressfulDay)  // off again
        guard case .drink(var drink) = model.selected[.lateCaffeine] else { return XCTFail() }
        drink.volumeMl = 300
        model.update(.lateCaffeine, .drink(drink))
        model.setTime(.lateCaffeine, date(today, 17, 45))
        model.done(context: context)

        // Two drinks and one food, each in its own meal, and one walk.
        XCTAssertEqual(try counts(), [before[0] + 3, before[1] + 2, before[2] + 1, before[3] + 1,
                                      before[4], before[5] + 1])
        let coffee = try XCTUnwrap(stored(Drink.self).first { $0.timestamp == date(today - 1, 17, 45) })
        XCTAssertEqual(coffee.volume, 300)
        XCTAssertEqual(coffee.caffeineMg, 120)
        XCTAssertEqual(coffee.calories, 60, accuracy: 0.001)
        XCTAssertEqual(try stored(Meal.self).filter { $0.timestamp == date(today - 1, 22) }.count, 1)
        XCTAssertEqual(try stored(ActivityEntry.self).filter { $0.start == date(today - 1, 18) }.count, 1)
    }

    func testDoneSavesStressForYesterday() throws {
        for day in historyDays(4) { try addStress(day: day, level: 4) }
        let model = makeModel()
        model.toggle(.stressfulDay)
        model.update(.stressfulDay, .stress(level: 5))
        model.done(context: context)
        let added = try stored(StressEntry.self).filter { $0.day == date(today - 1) }
        XCTAssertEqual(added.map(\.level), [5])
        XCTAssertEqual(added.map(\.status), [.confirmed])
    }

    func testDoneStoresTheUsualNight() throws {
        let model = makeModel()
        XCTAssertEqual(try stored(SleepEntry.self).count, 0)
        model.quality = 4
        model.done(context: context)
        let night = try XCTUnwrap(stored(SleepEntry.self).first)
        XCTAssertEqual(night.status, .confirmed)
        XCTAssertEqual(night.quality, 4)
        XCTAssertEqual(night.fromUsualTimes, true)
        XCTAssertEqual(night.end, date(today, 7))
    }

    func testDoneConfirmsASuggestedImport() throws {
        try addNight()
        let model = makeModel()
        model.done(context: context)
        let night = try XCTUnwrap(stored(SleepEntry.self).first)
        XCTAssertEqual(night.status, .confirmed)
        XCTAssertNil(night.quality)
    }

    func testRatedNightIsAlreadyLogged() throws {
        try addNight(status: .confirmed, quality: 2)
        try addEverything()
        XCTAssertNil(makeModel().night)
    }

    func testDoneNeverReplacesManualNight() throws {
        for quality in [nil, 3] as [Int?] {
            try context.fetch(FetchDescriptor<SleepEntry>()).forEach(context.delete)
            try context.save()
            defaults.removeObject(forKey: "morningCheckInHandledDay")
            settings = MorningCheckInSettings(defaults: defaults)
            try addEverything()
            try addNight(status: .confirmed, source: .manual, quality: quality)
            try addNight(end: date(today, 6, 30))
            let model = makeModel()
            XCTAssertEqual(model.night != nil, quality == nil)
            model.quality = model.night == nil ? nil : 5
            model.done(context: context)
            let nights = try stored(SleepEntry.self)
            XCTAssertEqual(nights.filter { $0.source == .manual }.map(\.status), [.confirmed])
            XCTAssertEqual(nights.filter { $0.source == .appleHealth }.map(\.status), [.suggested])
        }
    }

    func testDoneWritesNothingWhenNightChanged() throws {
        try addEverything()
        let model = makeModel()
        model.toggle(.alcohol)
        try addNight()
        let before = try counts()
        model.done(context: context)
        XCTAssertEqual(try counts(), before)
        XCTAssertNil(settings.handledDay)
        XCTAssertTrue(model.isShown)
        XCTAssertEqual(model.night?.entry.source, .appleHealth)
        XCTAssertNotNil(model.selected[.alcohol])
    }

    func testLoggedElsewhereIsNotDuplicated() throws {
        try addEverything()
        try addNight(status: .confirmed, quality: 3)
        let model = makeModel()
        model.toggle(.alcohol)
        model.toggle(.exercise)
        try addDrink("Beer", at: date(today - 1, 20), caffeine: 0, alcoholic: true)
        try addActivity(at: date(today - 1, 18), status: .suggested)
        let before = try counts()
        model.done(context: context)
        XCTAssertEqual(try counts(), before)
        XCTAssertFalse(model.isShown)
    }

    func testFailedSaveKeepsCardAndLeavesNothingPending() throws {
        try addEverything()
        let night = try addNight()
        let before = try counts()
        let model = makeModel()
        model.quality = 4
        model.toggle(.alcohol)
        model.toggle(.exercise)

        savesBeforeFailure = 0
        model.done(context: context)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(settings.handledDay)
        XCTAssertEqual(night.status, .suggested)
        XCTAssertNil(night.quality)
        XCTAssertEqual(Set(model.selected.keys), [.alcohol, .exercise])
        try context.save()
        XCTAssertEqual(try counts(), before)

        // The night and the drink save, the walk does not.
        savesBeforeFailure = 2
        model.done(context: context)
        XCTAssertEqual(Set(model.selected.keys), [.exercise])
        XCTAssertNil(settings.handledDay)

        savesBeforeFailure = nil
        model.done(context: context)
        try context.save()
        XCTAssertEqual(try counts(), [before[0] + 1, before[1] + 1, before[2], before[3] + 1,
                                      before[4], before[5]])
        XCTAssertFalse(model.isShown)
    }

    func testFailedUsualNightIsNotStored() throws {
        let model = makeModel()
        savesBeforeFailure = 0
        model.done(context: context)
        try context.save()
        XCTAssertEqual(try stored(SleepEntry.self).count, 0)
        XCTAssertTrue(model.isShown)
    }

    // MARK: - Today

    func testTodayHidesOnlyTheClaimedNight() throws {
        let today = TodayViewModel(
            settings: wellbeing, registeredKinds: [.sleep],
            offers: [.sleep: { try SleepRules.offer($0, store: $1, now: $2) }],
            calendar: calendar, now: { self.clock })
        today.reload(context: context)
        let revision = today.revision
        XCTAssertEqual(today.offers.count, 1)
        today.claimedNight = makeModel().claimedNight
        XCTAssertEqual(today.claimedNight, .offer)
        XCTAssertTrue(today.offers.isEmpty)

        try addNight()
        try addNight(end: date(self.today, 6, 30))
        today.reload(context: context)
        XCTAssertGreaterThan(today.revision, revision)
        let claim = try XCTUnwrap(makeModel().claimedNight)
        today.claimedNight = claim
        XCTAssertEqual(today.suggestions.count, 1)
        XCTAssertNotEqual(claim, .stored(try XCTUnwrap(today.suggestions.first).id))
        XCTAssertFalse(today.showsConfirmAll)

        today.goToPreviousDay()
        today.goToNextDay()
        XCTAssertEqual(today.suggestions.count, 1)
        today.claimedNight = nil
        XCTAssertEqual(today.suggestions.count, 2)
    }
}
