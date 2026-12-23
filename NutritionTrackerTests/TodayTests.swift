import XCTest
import SwiftData
import SwiftUI

// Like NutritionTrackerTests.swift, the sources under test are compiled into the bundle.

@MainActor
final class TodayTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: WellbeingSettings!
    private var clock = Date()

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUp() async throws {
        container = try WellbeingContainerFactory.make(inMemory: true)
        context = ModelContext(container)
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        settings = WellbeingSettings(defaults: defaults)
        clock = date(10, 12)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func makeModel(_ registered: Set<WellbeingKind> = []) -> TodayViewModel {
        let model = TodayViewModel(settings: settings, registeredKinds: registered,
                                   calendar: calendar, now: { self.clock })
        model.reload(context: context)
        return model
    }

    @discardableResult
    private func addSleep(day: Int = 10, status: EntryStatus = .suggested, externalID: String = "") throws -> SleepEntry {
        let entry = SleepEntry(start: date(day - 1, 23), end: date(day, 7), asleepMinutes: 450,
                               externalID: externalID, status: status)
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    @discardableResult
    private func addStress(day: Int = 10, status: EntryStatus = .suggested) throws -> StressEntry {
        let entry = StressEntry(day: date(day), level: 3, status: status, calendar: calendar)
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    @discardableResult
    private func addSunlight(day: Int = 10, status: EntryStatus = .suggested) throws -> SunlightEntry {
        let entry = SunlightEntry(day: date(day), minutes: 25, status: status, calendar: calendar)
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    private func addMeal(day: Int, hour: Int, carbs: Double, protein: Double, calories: Double) throws {
        let meal = Meal(name: "Meal", timestamp: date(day, hour))
        context.insert(meal)
        let food = FoodItem(name: "Food", weight: 100, nutrition: NutritionInfo(
            carbohydrates: carbs, protein: protein, calories: calories))
        context.insert(food)
        food.meal = meal
        try context.save()
    }

    /// Reads through a second context, so only saved values are seen.
    private func stored<E: PersistentModel>(_ type: E.Type) throws -> [E] {
        try ModelContext(container).fetch(FetchDescriptor<E>())
    }

    // MARK: - Actions

    func testConfirmPersists() throws {
        try addSleep()
        let model = makeModel()
        model.confirm(try XCTUnwrap(model.suggestions.first))
        XCTAssertEqual(try stored(SleepEntry.self).map(\.status), [.confirmed])
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertEqual(model.confirmed.map(\.kind), [.sleep])
    }

    @discardableResult
    private func addHealthStress() throws -> StressEntry {
        let entry = StressEntry(day: date(10), level: 4, evidence: "Possibly stressed", source: .appleHealth,
                                externalID: "hk:stress:2026-03-10", status: .suggested, calendar: calendar)
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    func testConfirmingHealthStressSuggestion() throws {
        try addHealthStress()
        let model = makeModel()
        model.confirm(try XCTUnwrap(model.suggestions.first))
        XCTAssertEqual(try stored(StressEntry.self).map(\.status), [.confirmed])
        XCTAssertEqual(model.confirmed.map(\.kind), [.stress])
    }

    func testDismissingHealthStressSuggestion() throws {
        try addHealthStress()
        let model = makeModel()
        model.dismiss(try XCTUnwrap(model.suggestions.first))
        XCTAssertEqual(try stored(StressEntry.self).map(\.status), [.dismissed])
    }

    func testConfirmAllSkipsHealthStress() throws {
        try addHealthStress()
        try addSleep()
        XCTAssertFalse(makeModel().showsConfirmAll)
        try addSunlight()
        let model = makeModel()
        XCTAssertTrue(model.showsConfirmAll)
        model.confirmAll()
        XCTAssertEqual(model.confirmed.count, 2)
        XCTAssertEqual(model.suggestions.map(\.kind), [.stress])
    }

    func testDismissPersists() throws {
        try addSleep()
        let model = makeModel()
        model.dismiss(try XCTUnwrap(model.suggestions.first))
        XCTAssertEqual(try stored(SleepEntry.self).map(\.status), [.dismissed])
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertTrue(model.confirmed.isEmpty)
    }

    func testConfirmAllConfirmsOnlyVisibleSuggestionsOfTheDay() throws {
        try addSleep()
        try addStress()
        try addSunlight()
        try addSleep(status: .dismissed)
        try addStress(day: 9)
        settings.setEnabled(false, for: .sunlight)

        makeModel().confirmAll()

        XCTAssertEqual(try stored(SleepEntry.self).map(\.statusRaw).sorted(), ["confirmed", "dismissed"])
        XCTAssertEqual(try stored(SunlightEntry.self).map(\.status), [.suggested])
        let stress = try stored(StressEntry.self).sorted { $0.day < $1.day }
        XCTAssertEqual(stress.map(\.status), [.suggested, .confirmed])
    }

    func testConfirmAllOfferedFromTwo() throws {
        let model = makeModel()
        XCTAssertFalse(model.showsConfirmAll)
        try addSleep()
        model.reload(context: context)
        XCTAssertFalse(model.showsConfirmAll)
        try addStress()
        model.reload(context: context)
        XCTAssertTrue(model.showsConfirmAll)
    }

    // MARK: - Kinds

    func testDisabledKindHidesCardAndQuickAdd() throws {
        try addSleep()
        try addSleep(status: .confirmed)
        try addStress()
        let model = makeModel([.sleep, .stress])
        XCTAssertEqual(model.quickAddKinds, [.sleep, .stress])

        settings.setEnabled(false, for: .sleep)
        XCTAssertEqual(model.suggestions.map(\.kind), [.stress])
        XCTAssertTrue(model.confirmed.isEmpty)
        XCTAssertEqual(model.quickAddKinds, [.stress])

        settings.setEnabled(true, for: .sleep)
        XCTAssertEqual(model.suggestions.map(\.kind), [.sleep, .stress])
        XCTAssertEqual(model.confirmed.map(\.kind), [.sleep])
        XCTAssertEqual(try stored(SleepEntry.self).map(\.statusRaw).sorted(), ["confirmed", "suggested"])
    }

    func testQuickAddOnlyForRegisteredKinds() throws {
        try addSleep()
        let bare = makeModel()
        XCTAssertTrue(bare.quickAddKinds.isEmpty)
        XCTAssertTrue(WellbeingKind.allCases.allSatisfy { !bare.canEdit($0) })
        XCTAssertEqual(bare.suggestions.map(\.kind), [.sleep])

        let model = makeModel([.sunlight])
        XCTAssertEqual(model.quickAddKinds, [.sunlight])
        XCTAssertTrue(model.canEdit(.sunlight))
        XCTAssertFalse(model.canEdit(.sleep))
    }

    func testSettingsDefaultOnAndPersist() {
        XCTAssertTrue(WellbeingKind.allCases.allSatisfy { settings.isEnabled($0) })
        settings.setEnabled(false, for: .stress)
        XCTAssertFalse(WellbeingSettings(defaults: defaults).isEnabled(.stress))
        XCTAssertTrue(WellbeingSettings(defaults: defaults).isEnabled(.sleep))

        defaults.set(["unknown", "body"], forKey: "wellbeingDisabledKinds")
        XCTAssertEqual(WellbeingSettings(defaults: defaults).disabled, [.body])
    }

    // MARK: - Layout

    /// The row may only choose between side by side and stacked: a title squeezed
    /// by a narrow button must not break into pieces.
    func testQuickAddLabelNeverWrapsWhenSqueezed() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            for kind in WellbeingKind.allCases {
                let host = UIHostingController(rootView: QuickAddLabel(kind: kind).dynamicTypeSize(size))
                let roomy = host.sizeThatFits(in: CGSize(width: 2000, height: 2000))
                let squeezed = host.sizeThatFits(in: CGSize(width: 40, height: 2000))
                XCTAssertEqual(squeezed, roomy, "\(kind.title) at \(size)")
            }
        }
    }

    // MARK: - Delete

    func testFailedDeleteLeavesNothingPending() throws {
        try addSleep(status: .confirmed)
        context.autosaveEnabled = false
        let model = TodayViewModel(settings: settings, registeredKinds: [], calendar: calendar,
                                   now: { self.clock }, save: { _ in throw CocoaError(.fileWriteUnknown) })
        model.reload(context: context)

        model.delete(try XCTUnwrap(model.confirmed.first))

        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(context.deletedModelsArray.isEmpty, "a later meal save would commit the delete")
        XCTAssertEqual(model.confirmed.count, 1)
        try context.save()
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<SleepEntry>()), 1)
    }

    func testDeleteManualEntryRemovesRow() throws {
        try addSleep(status: .confirmed)
        let model = makeModel()
        model.delete(try XCTUnwrap(model.confirmed.first))
        XCTAssertTrue(try stored(SleepEntry.self).isEmpty)
        XCTAssertTrue(model.confirmed.isEmpty)
        XCTAssertTrue(model.confirmed.isEmpty)
    }

    func testDeleteImportedEntryDismissesAndStaysDeleted() throws {
        let externalID = UUID().uuidString
        try addSleep(status: .confirmed, externalID: externalID)
        let model = makeModel()
        model.delete(try XCTUnwrap(model.confirmed.first))
        XCTAssertEqual(try stored(SleepEntry.self).map(\.status), [.dismissed])
        XCTAssertTrue(model.confirmed.isEmpty)

        let again = SleepEntry(start: date(9, 23), end: date(10, 7), asleepMinutes: 400, externalID: externalID)
        let result = try WellbeingStore(context: context, calendar: calendar).upsertSuggestion(again)
        XCTAssertEqual(result, .skipped)
    }

    // MARK: - Days, meals, text

    func testDayNavigation() throws {
        try addSleep(day: 10)
        try addStress(day: 9)
        let model = makeModel()
        XCTAssertFalse(model.canGoForward)
        model.goToNextDay()
        XCTAssertEqual(model.day, date(10))

        model.goToPreviousDay()
        XCTAssertEqual(model.day, date(9))
        XCTAssertEqual(model.suggestions.map(\.kind), [.stress])
        XCTAssertTrue(model.canGoForward)

        model.goToNextDay()
        XCTAssertEqual(model.day, date(10))
        XCTAssertEqual(model.suggestions.map(\.kind), [.sleep])
        XCTAssertFalse(model.canGoForward)

        clock = date(11, 1)
        XCTAssertEqual(model.day, date(11))
        model.goToPreviousDay()
        clock = date(12, 1)
        XCTAssertEqual(model.day, date(10))
    }

    func testMealTotalsForSelectedDayOnly() throws {
        try addMeal(day: 10, hour: 8, carbs: 10, protein: 5, calories: 100)
        try addMeal(day: 10, hour: 19, carbs: 20, protein: 15, calories: 300)
        try addMeal(day: 11, hour: 0, carbs: 99, protein: 99, calories: 999)
        let model = makeModel()
        XCTAssertEqual(model.mealTotal, NutritionInfo(carbohydrates: 30, protein: 20, calories: 400))
        XCTAssertEqual(model.mealCount, 2)

        model.goToPreviousDay()
        XCTAssertNil(model.mealTotal)
        XCTAssertEqual(model.mealCount, 0)
        XCTAssertEqual(try stored(Meal.self).count, 3)
    }

    func testIsEmpty() throws {
        let model = makeModel()
        XCTAssertTrue(model.isEmpty)

        try addSleep(status: .dismissed)
        try addStress()
        settings.setEnabled(false, for: .stress)
        model.reload(context: context)
        XCTAssertTrue(model.isEmpty)

        settings.setEnabled(true, for: .stress)
        XCTAssertFalse(model.isEmpty)

        settings.setEnabled(false, for: .stress)
        try addSunlight(status: .confirmed)
        model.reload(context: context)
        XCTAssertFalse(model.isEmpty)

        settings.setEnabled(false, for: .sunlight)
        XCTAssertTrue(model.isEmpty)
        try addMeal(day: 10, hour: 8, carbs: 1, protein: 1, calories: 10)
        model.reload(context: context)
        XCTAssertFalse(model.isEmpty)
    }

    func testSummaryText() {
        func text(_ entry: any WellbeingEntry, _ unit: MeasurementUnit = .metric) -> String {
            WellbeingKind.summary(of: entry, unit: unit)
        }
        XCTAssertEqual(text(SleepEntry(start: date(9, 23), end: date(10, 7), asleepMinutes: 450)), "7 h 30 min")
        XCTAssertEqual(text(ActivityEntry(kind: .walk, start: date(10, 8), durationMinutes: 30)), "Walk · 30 min")
        XCTAssertEqual(text(SunlightEntry(day: date(10), minutes: 25)), "25 min")
        XCTAssertEqual(text(StressEntry(day: date(10), level: 3)), "Somewhat stressful")
        XCTAssertEqual(text(StressEntry(day: date(10), level: 3, tags: [.money, .work])),
                       "Somewhat stressful · Work, Money")
        let weight = BodyMeasurement(kind: .weight, timestamp: date(10), weightKg: 70.5)
        XCTAssertEqual(text(weight), "70.5 kg")
        XCTAssertEqual(text(weight, .imperial), "155.4 lb")
        XCTAssertEqual(text(BodyMeasurement(kind: .bloodPressure, timestamp: date(10),
                                            systolic: 120, diastolic: 80)), "120/80")
        XCTAssertEqual(text(BodyMeasurement(kind: .weight, timestamp: date(10))), "—")
        XCTAssertEqual(text(BodyMeasurement(kind: .bloodPressure, timestamp: date(10), systolic: 120)), "—")
    }
}
