import XCTest
import SwiftData

// Like the other test files, the sources under test are compiled into the bundle.

@MainActor
final class StressTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: WellbeingSettings!
    private var clock = Date()

    private struct SaveFailed: Error {}

    private let calendar = StressTests.gregorian("UTC")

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
        clock = date(20, 18)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    /// A time in March 2026.
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar).date(from: DateComponents(year: 2026, month: 3, day: day,
                                                              hour: hour, minute: minute))!
    }

    private var store: WellbeingStore { WellbeingStore(context: context, calendar: calendar) }

    @discardableResult
    private func add(_ day: Int, _ level: Int, status: EntryStatus = .confirmed) throws -> StressEntry {
        let entry = StressEntry(day: date(day), level: level, status: status, calendar: calendar)
        try store.save(entry)
        return entry
    }

    /// Reads through a second context, so only saved values are seen.
    private func saved() throws -> [StressEntry] {
        try ModelContext(container).fetch(FetchDescriptor<StressEntry>(sortBy: [SortDescriptor(\.day)]))
    }

    private func setLevel(_ level: Int, _ day: Int = 20, at now: Date? = nil,
                          persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        try StressRules.setLevel(level, day: date(day), now: now ?? clock, context: context,
                                 calendar: calendar, persist: persist)
    }

    private func toggle(_ tag: StressTag, _ day: Int = 20) throws {
        try StressRules.toggleTag(tag, day: date(day), context: context, calendar: calendar)
    }

    private func save(_ level: Int, tags: [StressTag] = [], note: String = "", day: Int = 20,
                      persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        try StressRules.save(level: level, tags: tags, note: note, day: date(day), context: context,
                             calendar: calendar, persist: persist)
    }

    private func prompt(_ shown: Int, at now: Date) throws -> StressPrompt? {
        try StressRules.prompt(date(shown), store: store, now: now)
    }

    private func series(_ days: Int) throws -> [StressDay] {
        StressRules.series(try saved(), days: days, endingOn: date(20, 18), calendar: calendar)
    }

    private func model(registered: Set<WellbeingKind> = [.stress]) -> TodayViewModel {
        TodayViewModel(settings: settings, registeredKinds: registered,
                       dayCards: [.stress: StressRules.dayCard], withoutQuickAdd: [.stress],
                       calendar: calendar, now: { self.clock })
    }

    // MARK: - Visibility

    func testCardVisibilityByTimeOfDay() throws {
        let yesterday = StressPrompt(day: date(19), isYesterday: true)
        let today = StressPrompt(day: date(20), isYesterday: false)
        XCTAssertEqual(try prompt(20, at: date(20, 0)), yesterday)
        XCTAssertEqual(try prompt(20, at: date(20, 11, 59)), yesterday)
        XCTAssertNil(try prompt(20, at: date(20, 12)))
        XCTAssertNil(try prompt(20, at: date(20, 16, 59)))
        XCTAssertEqual(try prompt(20, at: date(20, 17)), today)
        XCTAssertEqual(try prompt(20, at: date(20, 23, 59)), today)
    }

    func testCardOnPastDays() throws {
        XCTAssertEqual(try prompt(19, at: date(20, 11, 59)), StressPrompt(day: date(19), isYesterday: true))
        XCTAssertNil(try prompt(19, at: date(20, 12)))
        XCTAssertNil(try prompt(19, at: date(20, 18)))
        XCTAssertNil(try prompt(18, at: date(20, 9)))
        XCTAssertNil(try prompt(18, at: date(20, 18)))
    }

    func testYesterdayCardAfterAnswering() throws {
        try setLevel(4, 19, at: date(20, 9))
        let answered = StressPrompt(day: date(19), isYesterday: true, level: 4)
        XCTAssertEqual(try prompt(20, at: date(20, 11, 59)), answered)
        XCTAssertNil(try prompt(20, at: date(20, 12)))

        // Answered the evening before: not asked again
        try setLevel(2, 20, at: date(20, 20))
        XCTAssertNil(try prompt(21, at: date(21, 9)))
    }

    func testCanAnswerWindow() {
        func can(_ day: Int, _ now: Date) -> Bool {
            StressRules.canAnswer(date(day), now: now, calendar: calendar)
        }
        XCTAssertTrue(can(20, date(20, 17)))
        XCTAssertFalse(can(20, date(20, 16, 59)))
        XCTAssertTrue(can(19, date(20, 11, 59)))
        XCTAssertFalse(can(19, date(20, 12)))
        XCTAssertFalse(can(18, date(20, 9)))
        XCTAssertFalse(can(18, date(20, 18)))
    }

    // MARK: - Saving

    func testOneTapSavesCompleteEntry() throws {
        try setLevel(4)
        let rows = try saved()
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.level, 4)
        XCTAssertEqual(row.day, date(20))
        XCTAssertEqual(row.status, .confirmed)
        XCTAssertEqual(row.source, .manual)
        XCTAssertEqual(row.tags, [])
        XCTAssertEqual(row.note, "")
        XCTAssertEqual(row.answeredAt, clock)
    }

    func testOneEntryPerDay() throws {
        try setLevel(2)
        try toggle(.work)
        try save(2, tags: [.work], note: "long day")
        try setLevel(5)
        var rows = try saved()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.level, 5)
        XCTAssertEqual(rows.first?.tags, [.work])
        XCTAssertEqual(rows.first?.note, "long day")

        try add(19, 1)
        try add(19, 2)
        try setLevel(3, 19)
        rows = try saved().filter { $0.day == date(19) }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.status == .confirmed }.map(\.level), [3])
        XCTAssertEqual(rows.filter { $0.status == .dismissed }.count, 1)

        var saves = 0
        try setLevel(5) { _ in saves += 1 }
        XCTAssertEqual(saves, 0)
    }

    func testYesterdayAnswerFromToday() throws {
        clock = date(20, 9)
        let model = model()
        model.reload(context: context)
        guard case .stress(let shown?) = model.dayCards.first?.card else { return XCTFail("no prompt") }
        XCTAssertEqual(model.day, date(20))

        model.perform { context, _, now, persist in
            try StressRules.setLevel(4, day: shown.day, now: now, context: context,
                                     calendar: self.calendar, persist: persist)
        }

        XCTAssertEqual(try saved().map(\.day), [date(19)])
        XCTAssertEqual(model.dayCards.first?.card,
                       .stress(StressPrompt(day: date(19), isYesterday: true, level: 4)))
    }

    func testTagsAndNoteAreOptional() throws {
        try toggle(.work)
        XCTAssertEqual(try saved().count, 0)

        try setLevel(3)
        try toggle(.work)
        XCTAssertEqual(try saved().first?.tags, [.work])
        try toggle(.work)
        XCTAssertEqual(try saved().first?.tags, [])

        try save(3, tags: [.other, .work, .other], note: "  " + String(repeating: "a", count: 250) + "\n")
        let row = try XCTUnwrap(saved().first)
        XCTAssertEqual(row.tags, [.work, .other])
        XCTAssertEqual(row.tagsRaw, "work,other")
        XCTAssertEqual(row.note, String(repeating: "a", count: 200))
        row.tagsRaw = "money,weather"
        XCTAssertEqual(row.tags, [.money])
    }

    func testFailedSaveLeavesNothingPending() throws {
        let fail: (ModelContext) throws -> Void = { _ in throw SaveFailed() }
        XCTAssertThrowsError(try setLevel(3, persist: fail))
        // Whatever saves the shared context next stores nothing of the failed tap
        try context.save()
        XCTAssertEqual(try saved().count, 0)

        try add(20, 2)
        try add(20, 1, status: .suggested)
        XCTAssertThrowsError(try setLevel(5, persist: fail))
        XCTAssertThrowsError(try save(4, tags: [.family], note: "x", persist: fail))
        let rows = try store.stress(on: date(20))
        let kept = try XCTUnwrap(rows.first { $0.level == 2 })
        XCTAssertEqual(kept.tags, [])
        XCTAssertEqual(kept.note, "")
        XCTAssertNil(kept.answeredAt)
        XCTAssertEqual(kept.status, .confirmed)
        XCTAssertEqual(rows.first { $0.level == 1 }?.status, .suggested)
    }

    // MARK: - History

    func testMissedDaysStayMissing() throws {
        try add(15, 4)
        try add(18, 5)
        let week = try series(7)
        XCTAssertEqual(week.map(\.day), (14...20).map { date($0) })
        XCTAssertEqual(week.filter { $0.level == nil }.count, 5)
        XCTAssertEqual(StressRules.average(week), 4.5)
        XCTAssertNil(StressRules.average(StressRules.series([], days: 7, endingOn: date(20), calendar: calendar)))
        XCTAssertEqual(try series(30).count, 30)

        _ = try prompt(20, at: date(20, 9))
        _ = try prompt(20, at: date(20, 18))
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try saved().count, 2)
    }

    func testSeriesIgnoresUnconfirmed() throws {
        try add(18, 4, status: .suggested)
        try add(19, 5, status: .dismissed)
        XCTAssertEqual(try series(7).compactMap(\.level), [])
    }

    func testDayAfterTimeZoneChange() throws {
        let paris = Self.gregorian("Europe/Paris")
        try store.save(StressEntry(day: date(10, in: paris), level: 2, calendar: paris))
        for zone in ["UTC", "America/New_York"] {
            let other = Self.gregorian(zone)
            let otherStore = WellbeingStore(context: context, calendar: other)
            XCTAssertEqual(try StressRules.rows(on: date(10, in: other), store: otherStore).count, 1, zone)
            XCTAssertEqual(try StressRules.rows(on: date(9, in: other), store: otherStore).count, 0, zone)
            XCTAssertEqual(try StressRules.rows(on: date(11, in: other), store: otherStore).count, 0, zone)
        }
    }

    // MARK: - Today

    func testNoQuickAddForStress() {
        let model = model(registered: [.sleep, .stress])
        model.reload(context: context)
        XCTAssertEqual(model.quickAddKinds, [.sleep])
        XCTAssertTrue(model.canEdit(.stress))
        XCTAssertEqual(model.dayCards.map(\.kind), [.stress])
        settings.setEnabled(false, for: .stress)
        XCTAssertTrue(model.dayCards.isEmpty)
    }

    // MARK: - Suggestions from Apple Health (NUTRA-21)

    private let evidence = "Possibly stressed\nHRV 28 ms vs your usual 45"

    @discardableResult
    private func suggest(_ day: Int, status: EntryStatus = .suggested) throws -> StressEntry {
        let entry = StressEntry(day: date(day), level: 4, evidence: evidence, source: .appleHealth,
                                externalID: "hk:stress:2026-03-\(day)", status: status, calendar: calendar)
        try store.save(entry)
        return entry
    }

    func testCheckInPrefillsFromSuggestion() throws {
        for (day, now, level) in [(20, date(20, 18), 4), (19, date(20, 9), 2)] {
            try suggest(day)
            var asked = try XCTUnwrap(prompt(20, at: now))
            XCTAssertNil(asked.level)
            XCTAssertEqual(asked.suggestedLevel, 4)
            XCTAssertEqual(asked.evidence, evidence)

            try setLevel(level, day, at: now)

            let rows = try saved().filter { StressRules.dayOf($0, calendar: calendar) == date(day) }
            XCTAssertEqual(rows.map(\.status), [.confirmed])
            XCTAssertEqual(rows.map(\.level), [level])
            XCTAssertEqual(rows.map(\.externalID), ["hk:stress:2026-03-\(day)"])
            asked = try XCTUnwrap(prompt(20, at: now))
            XCTAssertEqual(asked.level, level)
            XCTAssertNil(asked.suggestedLevel)
        }
    }

    func testDismissedSuggestionDoesNotPrefill() throws {
        try suggest(20, status: .dismissed)
        XCTAssertEqual(try prompt(20, at: date(20, 18)), StressPrompt(day: date(20), isYesterday: false))
    }

    func testEditorSaveConfirmsSuggestion() throws {
        try suggest(20)
        try save(2)
        XCTAssertEqual(try saved().map(\.status), [.confirmed])
        XCTAssertEqual(try saved().map(\.level), [2])
    }
}
