import XCTest
import SwiftData

// Like the other test files, the sources under test are compiled into the bundle.

private final class DaylightSource: HealthDataSource {
    let isAvailable = true
    var minutes = 0.0
    var day = Date()

    func requestReadAccess() async throws {}

    func stressSignals(from: Date, to: Date, calendar: Calendar) async throws -> StressSignals {
        StressSignals()
    }

    func samples(from: Date, to: Date, calendar: Calendar) async throws -> HealthSamples {
        HealthSamples(daylight: [DaylightTotal(day: day, minutes: minutes)])
    }
}

@MainActor
final class SunlightTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: WellbeingSettings!
    private var clock = Date()

    private struct SaveFailed: Error {}

    private let calendar = SunlightTests.gregorian("UTC")

    private static func gregorian(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    override func setUp() async throws {
        container = try WellbeingContainerFactory.make(inMemory: true)
        context = ModelContext(container)
        context.autosaveEnabled = false
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        settings = WellbeingSettings(defaults: defaults)
        clock = date(3, 20, 12)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @discardableResult
    private func add(_ day: Int, _ minutes: Int, source: WellbeingSource = .manual,
                     externalID: String = "", status: EntryStatus = .confirmed) throws -> SunlightEntry {
        let entry = SunlightEntry(day: date(3, day), minutes: minutes, source: source,
                                  externalID: externalID, status: status, calendar: calendar)
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    /// Reads through a second context, so only saved values are seen.
    private func saved() throws -> [SunlightEntry] {
        try ModelContext(container).fetch(FetchDescriptor<SunlightEntry>(sortBy: [SortDescriptor(\.day)]))
    }

    private func set(_ minutes: Int, _ day: Int = 20,
                     persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        try SunlightRules.set(minutes, day: date(3, day), context: context, calendar: calendar,
                              persist: persist)
    }

    private func value(_ day: Int = 20) throws -> SunlightEntry? {
        SunlightRules.value(of: try SunlightRules.rows(
            on: date(3, day), store: WellbeingStore(context: context, calendar: calendar)))
    }

    private func makeModel(failing: Bool = false) -> TodayViewModel {
        let model = TodayViewModel(settings: settings, registeredKinds: [.sunlight],
                                   dayCards: [.sunlight: { _, _, _ in .entries }],
                                   calendar: calendar, now: { self.clock },
                                   save: { context in
                                       if failing { throw SaveFailed() }
                                       try context.save()
                                   })
        model.reload(context: context)
        return model
    }

    // MARK: - One value per day

    func testSunlightChipStoresOneValue() throws {
        try add(19, 30)
        try set(15)
        XCTAssertEqual(try saved().count, 2)
        var today = try XCTUnwrap(value())
        XCTAssertEqual(today.minutes, 15)
        XCTAssertEqual(today.source, .manual)
        XCTAssertEqual(today.status, .confirmed)

        try set(60)
        XCTAssertEqual(try saved().map(\.minutes), [30, 60])
        var saves = 0
        try set(60, persist: { saves += 1; try $0.save() })
        XCTAssertEqual(saves, 0)
        today = try XCTUnwrap(value())
        XCTAssertEqual(today.minutes, 60)
        XCTAssertEqual(try value(19)?.minutes, 30)

        try set(0)
        XCTAssertEqual(try value()?.minutes, 0)
    }

    func testSunlightReplacesImportedAndReimportDoesNotAddBack() async throws {
        for confirmFirst in [false, true] {
            try await setUp()
            let source = DaylightSource()
            source.day = date(3, 20)
            source.minutes = 47
            let importer = HealthImporter(source: source, container: container, defaults: defaults,
                                          calendar: calendar, now: { self.clock })
            await importer.connect()
            context = container.mainContext
            let imported = try XCTUnwrap(value())
            XCTAssertEqual(imported.status, .suggested)
            if confirmFirst {
                imported.status = .confirmed
                try context.save()
            }

            try set(15)
            source.minutes = 90
            await importer.importNow()

            XCTAssertNil(importer.lastError)
            let rows = try saved()
            XCTAssertEqual(rows.map(\.minutes), [15])
            XCTAssertEqual(rows.map(\.source), [.manual])
            XCTAssertEqual(rows.map(\.status), [.confirmed])
            try await tearDown()
        }
    }

    func testSunlightDeleteThenChipRevivesDismissedRow() throws {
        try add(20, 47, source: .appleHealth, externalID: "hk:daylight:2026-03-20")
        let model = makeModel()
        model.delete(try XCTUnwrap(model.items(of: .sunlight).first))
        XCTAssertNil(try value())

        try set(30)

        XCTAssertEqual(try saved().count, 1)
        XCTAssertEqual(try value()?.minutes, 30)
        XCTAssertEqual(try saved().first?.externalID, "hk:daylight:2026-03-20")
    }

    func testSunlightDuplicatesCollapse() throws {
        let manual = try add(20, 15)
        let imported = try add(20, 50, source: .appleHealth, externalID: "hk:daylight:2026-03-20",
                               status: .suggested)
        XCTAssertEqual(try value()?.minutes, 15)

        XCTAssertThrowsError(try set(60, persist: { _ in throw SaveFailed() }))
        XCTAssertEqual(manual.minutes, 15)
        XCTAssertEqual(manual.status, .confirmed)
        XCTAssertEqual(imported.status, .suggested)

        try set(60)
        XCTAssertEqual(try saved().filter { $0.status != .dismissed }.map(\.minutes), [60])
        XCTAssertEqual(try saved().count, 2)
    }

    func testSunlightRowFromAnotherTimeZoneIsSameDay() throws {
        let tokyo = Self.gregorian("Asia/Tokyo")
        let row = SunlightEntry(day: date(3, 20, in: tokyo), minutes: 40, source: .appleHealth,
                                externalID: "hk:daylight:2026-03-20", calendar: tokyo)
        try WellbeingStore(context: context, calendar: calendar).save(row)
        XCTAssertEqual(try value(20)?.minutes, 40)
        XCTAssertNil(try value(19))

        try set(15)
        XCTAssertEqual(try saved().map(\.minutes), [15])
    }

    // MARK: - Missing

    func testSunlightMissingIsNotZero() throws {
        try add(17, 0)
        try add(18, 25, status: .suggested)
        try add(19, 25, status: .dismissed)
        try add(20, 30)
        let series = SunlightRules.series(try saved(), days: 7, endingOn: clock, calendar: calendar)
        XCTAssertEqual(series.map(\.day), (14...20).map { date(3, $0) })
        XCTAssertEqual(series.map(\.minutes), [nil, nil, nil, 0, nil, nil, 30])
        XCTAssertEqual(SunlightRules.average(series), 15)
        XCTAssertNil(SunlightRules.average(
            SunlightRules.series([], days: 7, endingOn: clock, calendar: calendar)))

        XCTAssertEqual(SunlightRules.text(minutes: 0, isManual: true), "None")
        XCTAssertEqual(SunlightRules.text(minutes: 0, isManual: false), "None")
        XCTAssertEqual(SunlightRules.text(minutes: 60, isManual: true), "1 hour or more")
        XCTAssertEqual(SunlightRules.text(minutes: 15, isManual: true), "About 15 min")
        XCTAssertEqual(SunlightRules.text(minutes: 60, isManual: false), "60 min")
        XCTAssertEqual(SunlightRules.text(minutes: 25, isManual: true), "25 min")
    }

    // MARK: - Today screen

    func testSunlightOneTapThroughModel() throws {
        func tap(_ model: TodayViewModel) {
            model.perform { context, day, _, persist in
                try SunlightRules.set(30, day: day, context: context, calendar: self.calendar,
                                      persist: persist)
            }
        }
        let failing = makeModel(failing: true)
        tap(failing)
        XCTAssertNotNil(failing.errorMessage)
        try context.save()
        XCTAssertTrue(try saved().isEmpty)

        let model = makeModel()
        tap(model)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try saved().map(\.minutes), [30])
        XCTAssertEqual(model.items(of: .sunlight).count, 1)
        XCTAssertEqual(model.confirmed.map(\.kind), [.sunlight])
    }

    func testDisabledKindHidesDayCard() {
        let model = makeModel()
        XCTAssertEqual(model.dayCards.map(\.kind), [.sunlight])
        settings.setEnabled(false, for: .sunlight)
        XCTAssertTrue(model.dayCards.isEmpty)
    }
}
