import XCTest
import SwiftData

// Like the other test files, the sources under test are compiled into the bundle.

@MainActor
final class ActivityTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: WellbeingSettings!
    private var clock = Date()

    private struct SaveFailed: Error {}

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2  // Monday
        return c
    }()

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

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func activity(_ kind: ActivityKind, _ start: Date, _ minutes: Int = 30,
                          source: WellbeingSource = .manual, externalID: String = "",
                          status: EntryStatus = .confirmed) -> ActivityEntry {
        ActivityEntry(kind: kind, start: start, durationMinutes: minutes, source: source,
                      externalID: externalID, status: status)
    }

    @discardableResult
    private func store(_ entry: ActivityEntry) throws -> ActivityEntry {
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    /// Reads through a second context, so only saved values are seen.
    private func saved() throws -> [ActivityEntry] {
        try ModelContext(container).fetch(FetchDescriptor<ActivityEntry>(sortBy: [SortDescriptor(\.start)]))
    }

    private func usual(_ entries: [ActivityEntry]) -> [UsualActivity] {
        ActivityRules.usual(from: entries, now: clock, calendar: calendar)
    }

    private func makeModel(failing: Bool = false) -> TodayViewModel {
        let model = TodayViewModel(settings: settings, registeredKinds: [.activity],
                                   dayCards: [.activity: ActivityRules.dayCard],
                                   calendar: calendar, now: { self.clock },
                                   save: { context in
                                       if failing { throw SaveFailed() }
                                       try context.save()
                                   })
        model.reload(context: context)
        return model
    }

    private func log(_ kind: ActivityKind, _ minutes: Int, in model: TodayViewModel) {
        model.perform { context, day, now, persist in
            try ActivityRules.log(UsualActivity(kind: kind, minutes: minutes), day: day,
                                  context: context, now: now, calendar: self.calendar, persist: persist)
        }
    }

    // MARK: - A typed time

    func testLogWithExplicitStart() throws {
        try ActivityRules.log(UsualActivity(kind: .walk, minutes: 30), day: date(3, 20), start: date(3, 20, 7),
                              context: context, now: clock, calendar: calendar,
                              persist: { try $0.save() })
        XCTAssertEqual(try saved().map(\.start), [date(3, 20, 7)])
    }

    // MARK: - Most used

    func testUsualRanksByCountThenRecencyAndCapsAtThree() {
        var entries = (1...4).map { activity(.walk, date(3, $0, 8)) }
        entries += [activity(.run, date(3, 1, 9)), activity(.run, date(3, 2, 9))]
        entries += [activity(.cycle, date(3, 3, 9)), activity(.cycle, date(3, 4, 9))]
        entries += [activity(.swim, date(3, 19, 9)), activity(.yoga, date(3, 18, 9))]
        XCTAssertEqual(usual(entries).map(\.kind), [.walk, .cycle, .run])
    }

    func testUsualCountsOnlyConfirmedRecentEntries() {
        let base = [activity(.walk, date(3, 1, 8), 20, source: .appleHealth, externalID: "a"),
                    activity(.run, date(3, 2, 8), 40)]
        let ignored = [
            activity(.run, date(3, 3, 8), 90, status: .suggested),
            activity(.run, date(3, 4, 8), 90, status: .dismissed),
            activity(.run, date(3, 20, 13), 90),   // after now
            activity(.run, date(3, 5, 8), 0),
            activity(.run, calendar.date(byAdding: .day, value: -91, to: date(3, 20))!, 90)
        ]
        XCTAssertEqual(usual(base + ignored), usual(base))
        XCTAssertEqual(usual(base), [UsualActivity(kind: .run, minutes: 40),
                                     UsualActivity(kind: .walk, minutes: 20)])
    }

    func testUsualDurationIsMedianOfLastTen() {
        func minutes(_ durations: [Int]) -> Int? {
            usual(durations.enumerated().map { activity(.walk, date(3, $0.offset + 1, 8), $0.element) })
                .first?.minutes
        }
        XCTAssertEqual(minutes([20, 30, 35, 30, 180]), 30)
        XCTAssertEqual(minutes([20, 25]), 23)
        // The two oldest of twelve are not used.
        XCTAssertEqual(minutes([600, 600, 10, 10, 10, 10, 10, 50, 50, 50, 50, 50]), 30)
    }

    func testNoHistoryGivesNoChips() {
        XCTAssertEqual(usual([]), [])
        let chips = usual([activity(.walk, date(3, 1, 8))])
        XCTAssertEqual(chips.map(\.title), ["Walk 30 min"])
    }

    // MARK: - One tap

    func testOneTapLogsConfirmedActivity() throws {
        try store(activity(.walk, date(3, 1, 8)))
        let model = makeModel()
        XCTAssertEqual(model.dayCards.map(\.card),
                       [.usualActivities([UsualActivity(kind: .walk, minutes: 30)])])

        log(.walk, 30, in: model)

        XCTAssertNil(model.errorMessage)
        let entry = try XCTUnwrap(saved().last)
        XCTAssertEqual(try saved().count, 2)
        XCTAssertEqual(entry.kind, .walk)
        XCTAssertEqual(entry.durationMinutes, 30)
        XCTAssertEqual(entry.start, date(3, 20, 11, 30))
        XCTAssertEqual(entry.source, .manual)
        XCTAssertEqual(entry.status, .confirmed)
        XCTAssertNil(entry.intensity)
        XCTAssertEqual(model.confirmed.map(\.kind), [.activity])
    }

    func testLogOnPastDayUsesUsualStartAndStaysOnThatDay() throws {
        func start(_ kind: ActivityKind, _ day: Date, _ history: [ActivityEntry]) -> Date {
            ActivityRules.startTime(for: kind, minutes: 30, day: day, history: history,
                                    now: clock, calendar: calendar)
        }
        let history = [activity(.walk, date(3, 1, 7)), activity(.walk, date(3, 2, 7, 30)),
                       activity(.walk, date(3, 3, 18)), activity(.run, date(3, 4, 21))]
        XCTAssertEqual(start(.walk, date(3, 18), history), date(3, 18, 7, 30))
        XCTAssertEqual(start(.swim, date(3, 18), history), date(3, 18, 12))
        clock = date(3, 20, 0, 10)
        XCTAssertEqual(start(.walk, date(3, 20), history), date(3, 20))
    }

    func testLogConfirmsOverlappingSuggestionInsteadOfDuplicating() throws {
        let imported = try store(activity(.walk, date(3, 20, 11, 20), 34, source: .appleHealth,
                                          externalID: "hk:workout:1", status: .suggested))
        let model = makeModel()
        log(.walk, 30, in: model)
        XCTAssertEqual(try saved().count, 1)
        XCTAssertEqual(imported.status, .confirmed)
        XCTAssertEqual(imported.durationMinutes, 34)
        XCTAssertEqual(try saved().first?.externalID, "hk:workout:1")

        // Another kind, or another time of day, is left alone.
        try store(activity(.run, date(3, 20, 11, 30), source: .appleHealth,
                           externalID: "hk:workout:2", status: .suggested))
        try store(activity(.cycle, date(3, 20, 6), source: .appleHealth,
                           externalID: "hk:workout:3", status: .suggested))
        log(.cycle, 30, in: model)
        XCTAssertEqual(try saved().count, 4)
        XCTAssertEqual(try saved().filter { $0.status == .suggested }.count, 2)
    }

    func testFailedLogLeavesNothingPending() throws {
        let imported = try store(activity(.walk, date(3, 20, 11, 30), status: .suggested))
        let model = makeModel(failing: true)
        log(.walk, 30, in: model)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(imported.status, .suggested)
        log(.run, 30, in: model)
        try context.save()
        XCTAssertEqual(try saved().map(\.status), [.suggested])
    }

    // MARK: - Editor

    func testActivityEditorSaveAndValidation() throws {
        func check(_ text: String, _ intensity: Int? = nil, start: Date? = nil) -> ActivityValidationError? {
            ActivityRules.validate(start: start ?? date(3, 20, 8), durationText: text,
                                   intensity: intensity, now: clock)
        }
        XCTAssertNil(check("1"))
        XCTAssertNil(check("1440", 3))
        XCTAssertEqual(check("0"), .invalidDuration)
        XCTAssertEqual(check("1441"), .invalidDuration)
        XCTAssertEqual(check("ten"), .invalidDuration)
        XCTAssertEqual(check("30", 4), .intensityOutOfRange)
        XCTAssertEqual(check("30", 0), .intensityOutOfRange)
        XCTAssertEqual(check("30", start: date(3, 20, 12, 1)), .startInFuture)

        try ActivityRules.save(editing: nil, kind: .yoga, start: date(3, 19, 8), minutes: 45,
                               intensity: 2, note: " calm \n", context: context, calendar: calendar)
        let added = try XCTUnwrap(saved().first)
        XCTAssertEqual(added.kind, .yoga)
        XCTAssertEqual(added.start, date(3, 19, 8))
        XCTAssertEqual(added.durationMinutes, 45)
        XCTAssertEqual(added.intensity, 2)
        XCTAssertEqual(added.note, "calm")
        XCTAssertEqual(added.source, .manual)
        XCTAssertEqual(added.status, .confirmed)

        let imported = activity(.run, date(3, 20, 8).addingTimeInterval(20), source: .appleHealth,
                                externalID: "hk:workout:1", status: .suggested)
        imported.sourceName = "Watch"
        try store(imported)
        let start = imported.start
        let fail: (ModelContext) throws -> Void = { _ in throw SaveFailed() }
        XCTAssertThrowsError(try ActivityRules.save(
            editing: imported, kind: .swim, start: date(3, 20, 9), minutes: 60, intensity: 1, note: "x",
            context: context, calendar: calendar, persist: fail))
        XCTAssertEqual(imported.kind, .run)
        XCTAssertEqual(imported.start, start)
        XCTAssertEqual(imported.durationMinutes, 30)
        XCTAssertNil(imported.intensity)
        XCTAssertEqual(imported.note, "")
        XCTAssertEqual(imported.status, .suggested)

        try ActivityRules.save(editing: imported, kind: .run, start: date(3, 20, 8), minutes: 31,
                               intensity: nil, note: "", context: context, calendar: calendar)
        XCTAssertEqual(imported.start, start)
        XCTAssertEqual(imported.status, .confirmed)
        XCTAssertEqual(imported.source, .appleHealth)
        XCTAssertEqual(imported.sourceName, "Watch")
        XCTAssertEqual(imported.externalID, "hk:workout:1")

        XCTAssertThrowsError(try ActivityRules.save(
            editing: nil, kind: .walk, start: date(3, 19, 9), minutes: 30, intensity: nil, note: "",
            context: context, calendar: calendar, persist: fail))
        try context.save()
        XCTAssertEqual(try saved().count, 2)
    }

    // MARK: - Weekly totals

    func testWeeklyTotalsByKind() {
        // 2026-03-02 and 2026-03-16 are Mondays.
        let entries = [
            activity(.run, date(3, 2, 8), 20),
            activity(.walk, date(3, 8, 23, 50), 30),     // Sunday: still the first week
            activity(.walk, date(3, 16, 0), 15),
            activity(.walk, date(3, 17, 8), 25),
            activity(.yoga, date(3, 18, 8), 50, source: .appleHealth),
            activity(.run, date(3, 19, 8), 99, status: .suggested),
            activity(.run, date(3, 19, 9), 99, status: .dismissed),
            activity(.run, date(3, 21, 8), 99),          // after today
            activity(.run, date(1, 5, 8), 99)            // more than 8 weeks ago
        ]
        let weeks = ActivityRules.weeklyTotals(entries, endingOn: clock, calendar: calendar)
        XCTAssertEqual(weeks, [
            ActivityWeek(weekStart: date(3, 16), total: 90,
                         byKind: [ActivityKindMinutes(kind: .walk, minutes: 40),
                                  ActivityKindMinutes(kind: .yoga, minutes: 50)]),
            ActivityWeek(weekStart: date(3, 2), total: 50,
                         byKind: [ActivityKindMinutes(kind: .walk, minutes: 30),
                                  ActivityKindMinutes(kind: .run, minutes: 20)])
        ])
    }

    func testDisabledKindHidesDayCard() {
        let model = makeModel()
        XCTAssertEqual(model.dayCards.map(\.kind), [.activity])
        settings.setEnabled(false, for: .activity)
        XCTAssertTrue(model.dayCards.isEmpty)
    }
}
