import XCTest
import SwiftData

// Like the other test files, the sources under test are compiled into the bundle.

@MainActor
final class CheckInTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var wellbeing: WellbeingSettings!
    private var settings: CheckInSettings!
    private var clock = Date()

    private struct SaveFailed: Error {}

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUp() async throws {
        container = try WellbeingContainerFactory.make(inMemory: true)
        context = ModelContext(container)
        context.autosaveEnabled = false
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        wellbeing = WellbeingSettings(defaults: defaults)
        settings = CheckInSettings(defaults: defaults)
        clock = date(20, 18)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    /// A time in 2026; March unless said otherwise.
    private func date(_ day: Int, _ hour: Int = 0, month: Int = 3) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func isDue(_ now: Date, last: Date?, _ interval: CheckInInterval,
                       enabled: Bool = true) -> Bool {
        CheckInRules.isDue(enabled: enabled, lastReading: last, interval: interval,
                           snoozedUntil: nil, now: now, calendar: calendar)
    }

    private func insert(_ entry: BodyMeasurement) throws {
        context.insert(entry)
        try context.save()
    }

    private func weight(_ kg: Double?, _ day: Int, status: EntryStatus = .confirmed) throws {
        try insert(BodyMeasurement(kind: .weight, timestamp: date(day, 7), weightKg: kg, status: status))
    }

    private func model(save: @escaping (ModelContext) throws -> Void = { try $0.save() }) -> TodayViewModel {
        let model = TodayViewModel(settings: wellbeing, registeredKinds: [.body],
                                   dayCards: [.body: CheckInRules.dayCard(settings: settings)],
                                   withoutQuickAdd: [.body], withoutEditor: [.body],
                                   calendar: calendar, now: { [unowned self] in self.clock }, save: save)
        model.reload(context: context)
        return model
    }

    private func prompts(_ model: TodayViewModel) -> [CheckInPrompt] {
        guard case .checkIns(let prompts)? = model.dayCards.first?.card else { return [] }
        return prompts
    }

    private func kinds(_ model: TodayViewModel) -> [BodyMeasurementKind] {
        prompts(model).map(\.kind)
    }

    private func saveWeight(_ kg: Double, in model: TodayViewModel) {
        model.perform(CheckInRules.saveWeight(kg: kg, calendar: calendar))
    }

    /// Reads through a second context, so only saved values are seen.
    private func saved() throws -> [BodyMeasurement] {
        try ModelContext(container).fetch(
            FetchDescriptor<BodyMeasurement>(sortBy: [SortDescriptor(\.timestamp)]))
    }

    // MARK: - Due dates

    func testDueDates() {
        XCTAssertFalse(isDue(date(7, 23), last: date(1, 7), .weekly))
        XCTAssertTrue(isDue(date(8, 0), last: date(1, 23), .weekly))
        XCTAssertFalse(isDue(date(14, 23), last: date(1, 7), .twoWeeks))
        XCTAssertTrue(isDue(date(15, 0), last: date(1, 23), .twoWeeks))
        let january = date(31, 9, month: 1)
        XCTAssertFalse(isDue(date(27, 23, month: 2), last: january, .monthly))
        XCTAssertTrue(isDue(date(28, month: 2), last: january, .monthly))
        XCTAssertTrue(isDue(date(1), last: nil, .monthly))
        XCTAssertFalse(isDue(date(1), last: nil, .weekly, enabled: false))
        XCTAssertFalse(isDue(date(30), last: date(1), .weekly, enabled: false))
    }

    func testSettingsDefaultsAndPersistence() {
        for kind in CheckInRules.kinds {
            XCTAssertFalse(settings.isEnabled(kind))
            XCTAssertEqual(settings.interval(for: kind), .twoWeeks)
            XCTAssertNil(settings.snoozedUntil(kind))
        }
        XCTAssertFalse(settings.anyEnabled)

        settings.setEnabled(true, for: .weight)
        settings.setInterval(.monthly, for: .weight)
        settings.snooze(.weight, now: clock, calendar: calendar)
        let again = CheckInSettings(defaults: defaults)
        XCTAssertTrue(again.isEnabled(.weight))
        XCTAssertTrue(again.anyEnabled)
        XCTAssertFalse(again.isEnabled(.bloodPressure))
        XCTAssertEqual(again.interval(for: .weight), .monthly)
        XCTAssertEqual(again.snoozedUntil(.weight), date(23))

        again.setEnabled(true, for: .weight)
        XCTAssertNil(again.snoozedUntil(.weight))

        defaults.set("daily", forKey: "checkIn.weight.interval")
        XCTAssertEqual(again.interval(for: .weight), .twoWeeks)
    }

    // MARK: - The card

    func testNoCardUnlessOnAndDue() throws {
        XCTAssertEqual(kinds(model()), [], "off by default, even with no readings")

        settings.setEnabled(true, for: .weight)
        try weight(70, 10)
        XCTAssertEqual(kinds(model()), [], "recent reading")

        clock = date(24, 8)
        let due = model()
        XCTAssertEqual(kinds(due), [.weight])
        XCTAssertEqual(prompts(due).first?.last?.weightKg, 70)
        XCTAssertFalse(due.quickAddKinds.contains(.body))
        XCTAssertFalse(due.canEdit(.body))

        due.goToPreviousDay()
        XCTAssertEqual(kinds(due), [], "past day")

        wellbeing.setEnabled(false, for: .body)
        XCTAssertTrue(model().dayCards.isEmpty)
    }

    func testDismissedFutureAndIncompleteReadingsIgnored() throws {
        settings.setEnabled(true, for: .weight)
        settings.setEnabled(true, for: .bloodPressure)
        try weight(70, 19, status: .dismissed)
        try weight(71, 21)
        try weight(nil, 19)
        try insert(BodyMeasurement(kind: .bloodPressure, timestamp: date(19), systolic: 120))
        XCTAssertEqual(kinds(model()), [.weight, .bloodPressure])
        XCTAssertNil(prompts(model()).first?.last)

        try weight(72, 19, status: .suggested)
        XCTAssertEqual(kinds(model()), [.bloodPressure])
    }

    func testSnooze() {
        settings.setEnabled(true, for: .weight)
        settings.setEnabled(true, for: .bloodPressure)
        let shown = model()
        shown.perform(CheckInRules.snooze(.weight, settings: settings, calendar: calendar))
        XCTAssertEqual(kinds(shown), [.bloodPressure])
        for day in [21, 22] {
            clock = date(day, 23)
            XCTAssertEqual(kinds(model()), [.bloodPressure])
        }
        clock = date(23, 0)
        XCTAssertEqual(kinds(model()), [.weight, .bloodPressure])
    }

    func testSaveCheckIn() throws {
        settings.setEnabled(true, for: .weight)
        let shown = model()
        saveWeight(70.5, in: shown)
        saveWeight(70.5, in: shown)

        let rows = try saved()
        XCTAssertEqual(rows.map(\.weightKg), [70.5])
        XCTAssertEqual(rows.map(\.source), [.manual])
        XCTAssertEqual(rows.map(\.status), [.confirmed])
        XCTAssertEqual(rows.map(\.timestamp), [clock])
        XCTAssertEqual(kinds(shown), [])

        settings.setEnabled(true, for: .bloodPressure)
        shown.perform(CheckInRules.savePressure(systolic: 80, diastolic: 120, calendar: calendar))
        saveWeight(10, in: shown)
        XCTAssertEqual(try saved().count, 1)
        shown.perform(CheckInRules.savePressure(systolic: 118, diastolic: 76, calendar: calendar))
        XCTAssertEqual(try saved().count, 2)
        XCTAssertNil(shown.errorMessage)
    }

    func testFailedSaveLeavesNothing() throws {
        settings.setEnabled(true, for: .weight)
        let shown = model(save: { _ in throw SaveFailed() })
        saveWeight(70, in: shown)
        XCTAssertNotNil(shown.errorMessage)
        XCTAssertEqual(kinds(shown), [.weight])
        try context.save()
        XCTAssertTrue(try saved().isEmpty)
    }

    // MARK: - Units, drafts, validation

    func testKgLbRoundTrip() {
        let imperial = MeasurementUnit.imperial
        XCTAssertEqual(imperial.kilograms(fromBodyWeight: imperial.bodyWeight(fromKg: 70.5)), 70.5,
                       accuracy: 1e-9)
        XCTAssertEqual(MeasurementUnit.metric.formatBodyWeightWithUnit(kg: 70.5), "70.5 kg")
        XCTAssertEqual(imperial.formatBodyWeightWithUnit(kg: 70.5), "155.4 lb")

        var typed = WeightDraft(kg: nil, unit: imperial)
        typed.type("155.4", unit: imperial)
        XCTAssertEqual(typed.kg ?? 0, 70.5, accuracy: 0.05)

        let exact = 70.123456
        var untouched = WeightDraft(kg: exact, unit: .metric)
        untouched.render(unit: imperial)
        XCTAssertEqual(untouched.text, "154.6")
        // A text field writes back what it was just given.
        untouched.type(untouched.text, unit: imperial)
        untouched.render(unit: .metric)
        XCTAssertEqual(untouched.kg, exact)
    }

    func testDrafts() {
        var draft = WeightDraft(kg: nil, unit: .metric)
        XCTAssertNil(draft.kg)
        XCTAssertEqual(draft.text, "")
        XCTAssertNil(draft.problem(unit: .metric))
        draft.step(by: 1, unit: .metric)
        XCTAssertEqual(draft.text, "70.0")
        draft.step(by: 1, unit: .metric)
        XCTAssertEqual(draft.text, "70.1")
        draft.step(by: -1, unit: .imperial)
        XCTAssertEqual(draft.text, "154.4")
        draft.type("70,5", unit: .metric)
        XCTAssertEqual(draft.kg, 70.5)
        for junk in ["abc", "nan", "inf", "1.2.3"] {
            draft.type(junk, unit: .metric)
            XCTAssertNil(draft.kg, junk)
            XCTAssertNotNil(draft.problem(unit: .metric), junk)
        }
        draft.type("500", unit: .metric)
        draft.step(by: 1, unit: .metric)
        XCTAssertEqual(draft.kg, 500)
        draft.type("700", unit: .metric)
        XCTAssertNil(draft.validKg)

        var pressure = PressureDraft(systolic: nil, diastolic: nil)
        XCTAssertNil(pressure.values)
        XCTAssertNil(pressure.problem)
        pressure.stepSystolic(by: 1)
        pressure.stepDiastolic(by: 1)
        XCTAssertEqual(pressure.values, PressureDraft.Values(systolic: 120, diastolic: 80))
        pressure.diastolic = "130"
        XCTAssertNil(pressure.values)
        XCTAssertEqual(pressure.problem, "Systolic must be higher than diastolic")
        pressure.systolic = "261"
        XCTAssertEqual(pressure.problem, "Systolic 60–260, diastolic 30–160 mmHg")
        pressure.stepSystolic(by: 1)
        XCTAssertEqual(pressure.systolic, "260")
    }

    func testValidation() {
        for (systolic, diastolic) in [(59, 50), (261, 90), (120, 29), (200, 161), (90, 90), (80, 90)] {
            XCTAssertFalse(CheckInRules.isValid(systolic: systolic, diastolic: diastolic),
                           "\(systolic)/\(diastolic)")
        }
        XCTAssertTrue(CheckInRules.isValid(systolic: 60, diastolic: 30))
        XCTAssertTrue(CheckInRules.isValid(systolic: 260, diastolic: 160))
        XCTAssertFalse(CheckInRules.isValid(weightKg: 19.9))
        XCTAssertFalse(CheckInRules.isValid(weightKg: 500.1))
        XCTAssertTrue(CheckInRules.isValid(weightKg: 20))
        XCTAssertTrue(CheckInRules.isValid(weightKg: 500))
    }

    // MARK: - Charts

    func testBodyHistoryPoints() {
        func entry(_ day: Int, _ kg: Double?, _ status: EntryStatus = .confirmed) -> BodyMeasurement {
            BodyMeasurement(kind: .weight, timestamp: date(day), weightKg: kg, status: status)
        }
        let entries = [entry(12, 71), entry(10, 70, .suggested), entry(11, 99, .dismissed),
                       entry(13, nil), entry(1, 60),
                       BodyMeasurement(kind: .bloodPressure, timestamp: date(14), systolic: 120, diastolic: 80),
                       BodyMeasurement(kind: .bloodPressure, timestamp: date(15), systolic: 120)]

        let weights = BodyHistory.weightPoints(entries, unit: .imperial, since: date(5))
        XCTAssertEqual(weights.map(\.date), [date(10), date(12)])
        XCTAssertEqual(weights.map(\.value), [70, 71].map(MeasurementUnit.imperial.bodyWeight(fromKg:)))

        let pressures = BodyHistory.pressurePoints(entries, since: date(5))
        XCTAssertEqual(pressures.map(\.date), [date(14)])
        XCTAssertEqual(pressures.map(\.systolic), [120])
        XCTAssertEqual(pressures.map(\.diastolic), [80])
    }
}
