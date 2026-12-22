import XCTest
import SwiftData

// Like NutritionTrackerTests.swift, the sources under test are compiled into the bundle.

@MainActor
final class SleepTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: WellbeingSettings!
    private var clock = Date()

    private struct SaveFailed: Error {}

    private let calendar = SleepTests.gregorian("UTC")

    private static func gregorian(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.firstWeekday = 2  // Monday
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

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
                      in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar).date(from: DateComponents(
            year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A night ending on March `day`. Bed times from noon on belong to the evening before.
    private func night(_ day: Int, bed: (Int, Int) = (23, 0), wake: (Int, Int) = (7, 0),
                       asleep: Int? = nil, quality: Int? = nil,
                       source: WellbeingSource = .manual, sourceName: String = "",
                       externalID: String = "", status: EntryStatus = .confirmed) -> SleepEntry {
        let start = date(3, bed.0 >= 12 && wake.0 < bed.0 ? day - 1 : day, bed.0, bed.1)
        let end = date(3, day, wake.0, wake.1)
        return SleepEntry(start: start, end: end,
                          asleepMinutes: asleep ?? SleepRules.elapsedMinutes(start: start, end: end),
                          quality: quality, source: source, sourceName: sourceName,
                          externalID: externalID, status: status)
    }

    @discardableResult
    private func store(_ entry: SleepEntry) throws -> SleepEntry {
        try WellbeingStore(context: context, calendar: calendar).save(entry)
        return entry
    }

    /// Reads through a second context, so only saved values are seen.
    private func saved() throws -> [SleepEntry] {
        try ModelContext(container).fetch(FetchDescriptor<SleepEntry>(sortBy: [SortDescriptor(\.end)]))
    }

    private func makeModel(failing: Bool = false) -> TodayViewModel {
        let model = TodayViewModel(settings: settings, registeredKinds: [.sleep],
                                   offers: [.sleep: SleepRules.offer],
                                   calendar: calendar, now: { self.clock },
                                   save: { context in
                                       if failing { throw SaveFailed() }
                                       try context.save()
                                   })
        model.reload(context: context)
        return model
    }

    private func offer(_ day: Int) throws -> SleepEntry? {
        try SleepRules.offer(date(3, day), store: WellbeingStore(context: context, calendar: calendar),
                             now: clock) as? SleepEntry
    }

    private func times(_ bedHour: Int, _ bedMinute: Int, _ wakeHour: Int, _ wakeMinute: Int) -> SleepClockTimes {
        SleepClockTimes(bedMinute: bedHour * 60 + bedMinute, wakeMinute: wakeHour * 60 + wakeMinute)
    }

    // MARK: - Usual times

    func testUsualTimesFallbackUntilFiveNights() {
        XCTAssertEqual(SleepRules.usualTimes(from: [], calendar: calendar), times(23, 0, 7, 0))
        var entries = (1...4).map { night($0, bed: (22, 0), wake: (6, 0)) }
        entries.append(night(5, bed: (22, 0), wake: (6, 0), status: .suggested))
        entries.append(night(6, bed: (22, 0), wake: (6, 0), status: .dismissed))
        entries.append(night(7, bed: (5, 0), wake: (6, 0)))  // under 180 minutes
        XCTAssertEqual(SleepRules.usualTimes(from: entries, calendar: calendar), times(23, 0, 7, 0))
        entries.append(night(8, bed: (22, 0), wake: (6, 0)))
        XCTAssertEqual(SleepRules.usualTimes(from: entries, calendar: calendar), times(22, 0, 6, 0))
    }

    func testUsualTimesAcrossMidnight() {
        func usual(_ beds: [(Int, Int)], wakes: [Int]) -> SleepClockTimes {
            let entries = beds.enumerated().map { index, bed in
                night(index + 2, bed: bed, wake: (7, wakes[index]))
            }
            return SleepRules.usualTimes(from: entries, calendar: calendar)
        }
        XCTAssertEqual(usual([(23, 40), (23, 50), (0, 10), (0, 20), (0, 30)], wakes: [30, 0, 15, 45, 5]),
                       times(0, 10, 7, 15))
        XCTAssertEqual(usual([(23, 30), (23, 40), (23, 50), (0, 10), (23, 45)], wakes: [0, 0, 0, 0, 0]),
                       times(23, 45, 7, 0))

        let daytime = [(11, 50), (11, 55), (12, 0), (12, 5), (12, 10)].enumerated().map { index, bed in
            night(index + 2, bed: bed, wake: (19, 0))
        }
        XCTAssertEqual(SleepRules.usualTimes(from: daytime, calendar: calendar), times(12, 0, 19, 0))
    }

    func testUsualTimesUsesLast14AndLongestPerDay() {
        var entries = (1...6).map { night($0, bed: (20, 0), wake: (4, 0)) }
        entries += (7...13).map { night($0, bed: (23, 0), wake: (7, 0)) }
        entries += (14...20).map { night($0, bed: (23, 10), wake: (7, 20)) }
        // A shorter second sleep on every one of the newest days changes nothing.
        entries += (7...20).map { night($0, bed: (13, 0), wake: (17, 0)) }
        XCTAssertEqual(SleepRules.usualTimes(from: entries, calendar: calendar), times(23, 5, 7, 10))
    }

    // MARK: - Validation

    func testValidation() {
        let start = date(3, 10, 23)
        func check(_ seconds: TimeInterval, _ quality: Int? = nil) -> SleepValidationError? {
            SleepRules.validate(start: start, end: start.addingTimeInterval(seconds), quality: quality)
        }
        XCTAssertEqual(check(0), .endNotAfterStart)
        XCTAssertEqual(check(-60), .endNotAfterStart)
        XCTAssertNil(check(86_400))
        XCTAssertEqual(check(86_460), .longerThan24Hours)
        XCTAssertEqual(check(3600, 0), .qualityOutOfRange)
        XCTAssertEqual(check(3600, 6), .qualityOutOfRange)
        XCTAssertNil(check(3600, 1))
        XCTAssertNil(check(3600, 5))
    }

    // MARK: - Days

    func testDayAssignmentAcrossDaylightSaving() {
        let la = Self.gregorian("America/Los_Angeles")
        for (month, day, minutes) in [(3, 8, 420), (11, 1, 540)] {
            let wakeDay = date(month, day, in: la)
            let (start, end) = SleepRules.interval(for: .fallback, wakeDay: wakeDay, calendar: la)
            XCTAssertEqual(start, la.date(byAdding: .day, value: -1, to: wakeDay).map {
                la.date(bySettingHour: 23, minute: 0, second: 0, of: $0)!
            })
            XCTAssertEqual(SleepRules.elapsedMinutes(start: start, end: end), minutes)
            let entry = SleepEntry(start: start, end: end, asleepMinutes: minutes)
            XCTAssertEqual(entry.day(in: la), wakeDay)
        }

        // 02:30 does not exist on the spring-forward day.
        let spring = date(3, 8, in: la)
        let skipped = SleepRules.interval(for: times(23, 0, 2, 30), wakeDay: spring, calendar: la)
        XCTAssertEqual(la.startOfDay(for: skipped.end), spring)

        let series = SleepRules.series([], days: 7, endingOn: date(3, 11, 12, in: la), calendar: la)
        XCTAssertEqual(series.map(\.day), (5...11).map { date(3, $0, in: la) })
    }

    func testIntervalSameDayBedtime() {
        let day = date(3, 10)
        XCTAssertEqual(SleepRules.interval(for: times(0, 30, 7, 0), wakeDay: day, calendar: calendar).start,
                       date(3, 10, 0, 30))
        XCTAssertEqual(SleepRules.interval(for: times(23, 0, 7, 0), wakeDay: day, calendar: calendar).start,
                       date(3, 9, 23))
    }

    // MARK: - History

    func testWeeklyAverages() {
        // 2026-03-02 and 2026-03-09 are Mondays.
        let entries = [
            night(2, asleep: 400, quality: 2),                    // before the window, same week
            night(5, asleep: 440),
            night(6, asleep: 480, quality: 4),
            night(9, asleep: 300),
            night(10, bed: (6, 0), wake: (7, 0)),                 // short, but typed by hand
            night(11, asleep: 90, source: .appleHealth),          // nap
            night(12, asleep: 480, status: .suggested),
            night(12, asleep: 480, status: .dismissed)
        ]
        let weeks = SleepRules.weeklyAverages(entries, days: 7, endingOn: date(3, 11, 12), calendar: calendar)
        XCTAssertEqual(weeks.map(\.weekStart), [date(3, 9), date(3, 2)])
        XCTAssertEqual(weeks[0].averages, SleepAverages(minutes: 180, quality: nil, nights: 2))
        XCTAssertEqual(weeks[1].averages, SleepAverages(minutes: 440, quality: 3, nights: 3))
    }

    func testSeriesLeavesMissingDaysEmpty() {
        let entries = [night(18, asleep: 400, quality: 5), night(20, asleep: 500)]
        for days in [7, 30] {
            let series = SleepRules.series(entries, days: days, endingOn: clock, calendar: calendar)
            XCTAssertEqual(series.count, days)
            XCTAssertEqual(series.last?.day, date(3, 20))
            XCTAssertEqual(series.compactMap(\.minutes), [400, 500])
            XCTAssertNil(series[days - 2].minutes)
            XCTAssertNil(series[days - 2].quality)
            XCTAssertEqual(SleepRules.averages(series), SleepAverages(minutes: 450, quality: 5, nights: 2))
        }
        XCTAssertEqual(SleepRules.averages([]), SleepAverages(minutes: nil, quality: nil, nights: 0))
    }

    // MARK: - Offer

    func testOfferRules() throws {
        let empty = try XCTUnwrap(offer(10))
        XCTAssertEqual(empty.start, date(3, 9, 23))
        XCTAssertEqual(empty.end, date(3, 10, 7))
        XCTAssertEqual(empty.asleepMinutes, 480)
        XCTAssertNil(empty.quality)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SleepEntry>()), 0)

        try store(night(11, bed: (13, 0), wake: (14, 0), source: .appleHealth))
        XCTAssertNotNil(try offer(11))

        try store(night(12, asleep: 90, source: .appleHealth, status: .suggested))
        XCTAssertNil(try offer(12))
        try store(night(13))
        XCTAssertNil(try offer(13))
        try store(night(14, source: .appleHealth, status: .dismissed))
        XCTAssertNil(try offer(14))
        try store(night(15, bed: (13, 0), wake: (14, 0)))
        XCTAssertNil(try offer(15))

        clock = date(3, 20, 6, 59)
        XCTAssertNil(try offer(20))
        clock = date(3, 20, 7)
        XCTAssertNotNil(try offer(20))
    }

    func testAcceptOfferIsOneActionAndIdempotent() throws {
        let model = makeModel()
        let item = try XCTUnwrap(model.offers.first)
        XCTAssertFalse(model.isEmpty)
        model.accept(item)
        model.accept(item)
        XCTAssertTrue(model.offers.isEmpty)
        XCTAssertEqual(model.confirmed.count, 1)
        let entries = try saved()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].status, .confirmed)
        XCTAssertEqual(entries[0].source, .manual)
        XCTAssertEqual(entries[0].start, date(3, 19, 23))
        XCTAssertEqual(entries[0].end, date(3, 20, 7))
        XCTAssertNil(entries[0].quality)

        model.goToPreviousDay()
        model.confirm(try XCTUnwrap(model.offers.first), quality: 4)
        XCTAssertEqual(try saved().map(\.quality), [4, nil])
    }

    func testAcceptFailureLeavesNothingPending() throws {
        let model = makeModel(failing: true)
        model.accept(try XCTUnwrap(model.offers.first))
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.offers.count, 1)
        try context.save()
        XCTAssertTrue(try saved().isEmpty)
    }

    func testFaceConfirmsImportedNight() throws {
        let entry = try store(night(20, asleep: 430, source: .appleHealth, sourceName: "Oura",
                                    externalID: "night-1", status: .suggested))

        let failing = makeModel(failing: true)
        failing.confirm(try XCTUnwrap(failing.suggestions.first), quality: 2)
        XCTAssertNotNil(failing.errorMessage)
        XCTAssertNil(entry.quality)
        XCTAssertEqual(entry.status, .suggested)

        let model = makeModel()
        model.confirm(try XCTUnwrap(model.suggestions.first), quality: 2)
        let stored = try XCTUnwrap(saved().first)
        XCTAssertEqual(stored.status, .confirmed)
        XCTAssertEqual(stored.quality, 2)
        XCTAssertEqual(stored.asleepMinutes, 430)
        XCTAssertEqual(stored.externalID, "night-1")

        try store(night(19, status: .suggested))
        model.goToPreviousDay()
        model.confirm(try XCTUnwrap(model.suggestions.first))
        XCTAssertNil(try saved().first?.quality)
    }

    func testOfferHiddenWhenSleepDisabled() throws {
        try WellbeingStore(context: context, calendar: calendar).save(
            StressEntry(day: date(3, 20), level: 3, status: .suggested, calendar: calendar))
        let model = makeModel()
        XCTAssertEqual(model.offers.count, 1)
        XCTAssertFalse(model.showsConfirmAll)

        settings.setEnabled(false, for: .sleep)
        settings.setEnabled(false, for: .stress)
        XCTAssertTrue(model.offers.isEmpty)
        XCTAssertTrue(model.isEmpty)
    }

    // MARK: - Editing

    func testEditKeepsImportedAsleepMinutes() throws {
        let entry = try store(night(10, asleep: 430, source: .appleHealth, sourceName: "Oura",
                                    externalID: "night-1", status: .suggested))
        entry.end = entry.end.addingTimeInterval(20)  // imports are not on whole minutes
        try context.save()
        let end = entry.end

        try SleepRules.save(editing: entry, start: entry.start, end: date(3, 10, 7), quality: 3,
                            note: "  woke once \n", context: context, calendar: calendar)
        var stored = try XCTUnwrap(saved().first)
        XCTAssertEqual(stored.asleepMinutes, 430)
        XCTAssertEqual(stored.end, end)
        XCTAssertEqual(stored.quality, 3)
        XCTAssertEqual(stored.note, "woke once")
        XCTAssertEqual(stored.source, .appleHealth)
        XCTAssertEqual(stored.sourceName, "Oura")
        XCTAssertEqual(stored.externalID, "night-1")
        XCTAssertEqual(stored.status, .confirmed)

        try SleepRules.save(editing: entry, start: entry.start, end: date(3, 10, 8), quality: 3,
                            note: "", context: context, calendar: calendar)
        stored = try XCTUnwrap(saved().first)
        XCTAssertEqual(stored.asleepMinutes, 540)
    }

    func testSaveFailureRestores() throws {
        let entry = try store(night(10, asleep: 430, quality: 2, status: .suggested))
        let start = entry.start, end = entry.end
        let fail: (ModelContext) throws -> Void = { _ in throw SaveFailed() }

        XCTAssertThrowsError(try SleepRules.save(
            editing: entry, start: date(3, 9, 22), end: date(3, 10, 9), quality: 5, note: "x",
            context: context, calendar: calendar, persist: fail))
        XCTAssertEqual(entry.start, start)
        XCTAssertEqual(entry.end, end)
        XCTAssertEqual(entry.asleepMinutes, 430)
        XCTAssertEqual(entry.quality, 2)
        XCTAssertEqual(entry.note, "")
        XCTAssertEqual(entry.status, .suggested)

        XCTAssertThrowsError(try SleepRules.save(
            editing: nil, start: date(3, 11, 23), end: date(3, 12, 7), quality: nil, note: "",
            context: context, calendar: calendar, persist: fail))
        try context.save()
        XCTAssertEqual(try saved().count, 1)
    }

    // MARK: - Text

    func testCardAndSummaryText() {
        let locale = Locale(identifier: "en_US")
        let zone = TimeZone(identifier: "UTC")!
        let imported = night(10, bed: (23, 20), wake: (6, 45), asleep: 430,
                             source: .appleHealth, sourceName: "Oura")
        let text = SleepRules.cardText(imported, locale: locale, timeZone: zone)
        XCTAssertTrue(text.hasPrefix("Slept 7h 10m, 11:20"), text)
        XCTAssertTrue(text.contains(" to 6:45"), text)
        XCTAssertTrue(text.hasSuffix("(Oura)"), text)

        let draft = SleepRules.cardText(night(10), locale: locale, timeZone: zone)
        XCTAssertTrue(draft.hasPrefix("Did you sleep 11:00"), draft)

        XCTAssertEqual(WellbeingKind.summary(of: night(10, asleep: 450), unit: .metric), "7 h 30 min")
        XCTAssertEqual(WellbeingKind.summary(of: night(10, asleep: 450, quality: 4), unit: .metric),
                       "7 h 30 min · quality 4 of 5")
    }
}
