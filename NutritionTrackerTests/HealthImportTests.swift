import XCTest
import SwiftData
import HealthKit

// Like the other test files, the sources under test are compiled into the bundle.

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

/// A time in March 2026, UTC. Day 0 and below roll back into February.
private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
}

private let watch = "com.example.watch"
private let oura = "com.example.oura"

private func sleep(_ start: Date, _ end: Date, _ stage: SleepStage = .asleepUnspecified,
                   _ source: String = watch) -> SleepSample {
    SleepSample(start: start, end: end, stage: stage, sourceID: source,
                sourceName: source == oura ? "Oura" : "Watch")
}

private func workout(_ start: Date, _ end: Date, _ source: String = watch,
                     kind: ActivityKind = .run, uuid: UUID = UUID()) -> WorkoutSample {
    WorkoutSample(uuid: uuid, start: start, end: end, durationSeconds: end.timeIntervalSince(start),
                  kind: kind, sourceID: source, sourceName: source == oura ? "Oura" : "Watch")
}

private func pressure(_ date: Date, _ value: Double, systolic: Bool, _ source: String = watch) -> PressureSample {
    PressureSample(uuid: UUID(), date: date, mmHg: value, isSystolic: systolic,
                   sourceID: source, sourceName: "Cuff")
}

private func candidates(_ samples: HealthSamples, preferred: String? = nil) -> [HealthCandidate] {
    HealthMapping.candidates(from: samples, preferredSleepSource: preferred, calendar: utc)
}

private func sleeps(_ samples: [SleepSample], preferred: String? = nil) -> [HealthCandidate] {
    candidates(HealthSamples(sleep: samples), preferred: preferred)
}

private func asleep(_ candidate: HealthCandidate) -> Int? {
    if case let .sleep(minutes, _) = candidate.value { return minutes }
    return nil
}

private func isNap(_ candidate: HealthCandidate) -> Bool {
    if case let .sleep(_, nap) = candidate.value { return nap }
    return false
}

// MARK: - Mapping

final class HealthMappingTests: XCTestCase {
    func testNightCrossingMidnight() throws {
        let night = sleeps([
            sleep(at(1, 22, 45), at(2, 7, 15), .inBed),
            sleep(at(1, 23), at(2, 1), .core),
            sleep(at(2, 1), at(2, 2), .deep),
            sleep(at(2, 2), at(2, 2, 20), .awake),
            sleep(at(2, 2, 20), at(2, 7), .rem)
        ])
        XCTAssertEqual(night.count, 1)
        let only = try XCTUnwrap(night.first)
        XCTAssertEqual(only.externalID, "hk:sleep:night:2026-03-02")
        XCTAssertEqual(only.start, at(1, 23))
        XCTAssertEqual(only.end, at(2, 7))
        XCTAssertEqual(only.day(in: utc), at(2))
        XCTAssertEqual(asleep(only), 460)
        XCTAssertFalse(isNap(only))
    }

    func testOverlappingSamplesFromOneSourceCountOnce() {
        let night = sleeps([
            sleep(at(1, 23), at(2, 7)),
            sleep(at(1, 23), at(2, 3), .core),
            sleep(at(2, 2), at(2, 7), .deep)
        ])
        XCTAssertEqual(night.map(asleep), [480])
    }

    func testNapIsSeparateFromNight() {
        let result = sleeps([sleep(at(1, 23), at(2, 7)), sleep(at(2, 14), at(2, 14, 45))])
        XCTAssertEqual(result.map(isNap), [false, true])
        XCTAssertEqual(result.map(asleep), [480, 45])
        XCTAssertEqual(result.last?.externalID, "hk:sleep:nap:\(Int(at(2, 14).timeIntervalSince1970))")

        let daySleep = sleeps([sleep(at(2, 9), at(2, 16))])
        XCTAssertEqual(daySleep.map(isNap), [false])
        XCTAssertEqual(daySleep.first?.externalID, "hk:sleep:night:2026-03-02")
    }

    func testEveningDozeIsANap() {
        let alone = sleeps([sleep(at(9, 20), at(9, 20, 45), .core)])
        XCTAssertEqual(alone.map(isNap), [true])
        XCTAssertEqual(alone.map { $0.day(in: utc) }, [at(9)])
        XCTAssertEqual(alone.first?.externalID, "hk:sleep:nap:\(Int(at(9, 20).timeIntervalSince1970))")

        let withNight = sleeps([sleep(at(9, 20), at(9, 20, 45)), sleep(at(9, 23), at(10, 7))])
        XCTAssertEqual(withNight.map(isNap), [false, true])
        XCTAssertEqual(withNight.map(asleep), [480, 45])
    }

    func testBrokenNightKeepsItsEveningPart() {
        let result = sleeps([
            sleep(at(9, 20, 30), at(9, 21)),
            sleep(at(9, 22), at(9, 23, 30)),
            sleep(at(10, 1), at(10, 7))
        ])
        XCTAssertEqual(result.map(isNap), [false])
        XCTAssertEqual(result.map(asleep), [480])
    }

    func testDuplicateReadingsCollapse() {
        let result = candidates(HealthSamples(
            weights: [
                WeightSample(uuid: UUID(), date: at(2, 7), kg: 71.5, sourceName: "Scale"),
                WeightSample(uuid: UUID(), date: at(2, 7), kg: 71.5, sourceName: "Other app"),
                WeightSample(uuid: UUID(), date: at(2, 7, 1), kg: 72.5, sourceName: "Scale")
            ],
            pressures: [
                pressure(at(2, 8), 120, systolic: true), pressure(at(2, 8), 80, systolic: false),
                pressure(at(2, 8), 120, systolic: true, oura), pressure(at(2, 8), 80, systolic: false, oura)
            ]))
        XCTAssertEqual(result.map(\.value), [
            .weight(kg: 71.5), .weight(kg: 72.5), .bloodPressure(systolic: 120, diastolic: 80)
        ])
    }

    func testTwoSourcesOneNightPicksMostDetail() {
        let result = sleeps([
            sleep(at(1, 22, 30), at(2, 7, 30)),
            sleep(at(1, 23), at(2, 2), .core, oura),
            sleep(at(2, 2), at(2, 4), .deep, oura),
            sleep(at(2, 4), at(2, 6), .rem, oura)
        ])
        XCTAssertEqual(result.map(asleep), [420])
        XCTAssertEqual(result.map(\.sourceName), ["Oura"])
    }

    func testPreferredSleepSource() {
        let samples = [
            sleep(at(1, 23), at(2, 7)),
            sleep(at(1, 23), at(2, 6), .deep, oura),
            sleep(at(2, 23), at(3, 6), .deep, oura)
        ]
        let result = sleeps(samples, preferred: watch)
        XCTAssertEqual(result.map(\.sourceName), ["Watch", "Oura"])
        XCTAssertEqual(result.map(asleep), [480, 420])
    }

    func testDisjointSegmentsFromTwoSourcesAreNotAdded() {
        let result = sleeps([sleep(at(1, 23), at(2, 1)), sleep(at(2, 3), at(2, 7), .asleepUnspecified, oura)])
        XCTAssertEqual(result.map(asleep), [240])
        XCTAssertEqual(result.map(\.sourceName), ["Oura"])
    }

    func testDuplicateWorkoutsCollapse() {
        let same = candidates(HealthSamples(workouts: [
            workout(at(2, 8), at(2, 8, 30)),
            workout(at(2, 8, 2), at(2, 8, 40), oura)
        ]))
        XCTAssertEqual(same.count, 1)
        XCTAssertEqual(same.first?.value, .workout(kind: .run, minutes: 38))

        let backToBack = candidates(HealthSamples(workouts: [
            workout(at(2, 8), at(2, 8, 30)),
            workout(at(2, 8, 25), at(2, 9))
        ]))
        XCTAssertEqual(backToBack.count, 2)
    }

    func testStageAndWorkoutTypeMapping() {
        let stages: [(HKCategoryValueSleepAnalysis, SleepStage)] = [
            (.inBed, .inBed), (.awake, .awake), (.asleepUnspecified, .asleepUnspecified),
            (.asleepCore, .core), (.asleepDeep, .deep), (.asleepREM, .rem)
        ]
        for (value, stage) in stages {
            XCTAssertEqual(HealthKitDataSource.stage(forCategoryValue: value.rawValue), stage)
        }
        XCTAssertNil(HealthKitDataSource.stage(forCategoryValue: 999))

        let kinds: [(HKWorkoutActivityType, ActivityKind)] = [
            (.walking, .walk), (.hiking, .walk), (.running, .run), (.cycling, .cycle),
            (.traditionalStrengthTraining, .strength), (.functionalStrengthTraining, .strength),
            (.swimming, .swim), (.yoga, .yoga), (.tennis, .other)
        ]
        for (type, kind) in kinds {
            XCTAssertEqual(HealthKitDataSource.kind(for: type), kind)
        }
    }

    func testReadTypes() {
        let expected: Set<HKObjectType> = [
            HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(), HKQuantityType(.stepCount),
            HKQuantityType(.timeInDaylight), HKQuantityType(.bodyMass),
            HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)
        ]
        XCTAssertEqual(HealthKitDataSource.readTypes, expected)
        XCTAssertFalse(HealthKitDataSource.readTypes.contains { $0 is HKCorrelationType })
    }

    func testDaylightWeightAndBloodPressure() {
        let weighed = UUID()
        let result = candidates(HealthSamples(
            daylight: [DaylightTotal(day: at(1), minutes: 0.2), DaylightTotal(day: at(2), minutes: 34.6)],
            weights: [WeightSample(uuid: weighed, date: at(2, 7), kg: 71.5, sourceName: "Scale")],
            pressures: [
                pressure(at(2, 8), 121.4, systolic: true),
                pressure(at(2, 8), 79.6, systolic: false),
                pressure(at(2, 9), 130, systolic: true),
                pressure(at(2, 9), 85, systolic: false, oura)
            ]))
        XCTAssertEqual(result.map(\.value), [
            .daylight(minutes: 35), .weight(kg: 71.5), .bloodPressure(systolic: 121, diastolic: 80)
        ])
        XCTAssertEqual(result.first?.externalID, "hk:daylight:2026-03-02")
        XCTAssertEqual(result.first?.sourceName, "Apple Health")
        XCTAssertEqual(result[1].externalID, "hk:weight:\(weighed.uuidString)")
    }
}

// MARK: - Importer

private final class FakeHealth: HealthDataSource {
    var isAvailable = true
    var data = HealthSamples()
    /// Daylight is summed per local day, so it depends on the calendar asking.
    var daylight: ((Calendar) -> [DaylightTotal])?
    var error: Error?
    var ranges: [(from: Date, to: Date)] = []
    var accessRequests = 0

    func requestReadAccess() async throws { accessRequests += 1 }

    func samples(from: Date, to: Date, calendar: Calendar) async throws -> HealthSamples {
        ranges.append((from, to))
        // Give a concurrent import the chance to start while this one is running.
        for _ in 0..<5 { await Task.yield() }
        if let error { throw error }
        var result = data
        if let daylight { result.daylight = daylight(calendar) }
        return result
    }
}

private struct FakeError: Error {}

@MainActor
final class HealthImporterTests: XCTestCase {
    private var fake: FakeHealth!
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite: String!
    private var now = at(10, 12)

    override func setUp() async throws {
        fake = FakeHealth()
        container = try WellbeingContainerFactory.make(inMemory: true)
        suite = "health-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        now = at(10, 12)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeImporter() -> HealthImporter {
        HealthImporter(source: fake, container: container, defaults: defaults, calendar: utc,
                       now: { [unowned self] in self.now })
    }

    private func connected() async -> HealthImporter {
        let importer = makeImporter()
        await importer.connect()
        return importer
    }

    private func rows<T: PersistentModel>(_ type: T.Type, in other: ModelContainer? = nil) throws -> [T] {
        try (other ?? container).mainContext.fetch(FetchDescriptor<T>())
    }

    private func nights() throws -> [SleepEntry] {
        try rows(SleepEntry.self).sorted { $0.start < $1.start }
    }

    private func everyID() throws -> [String] {
        try (rows(SleepEntry.self).map(\.externalID)
             + rows(ActivityEntry.self).map(\.externalID)
             + rows(SunlightEntry.self).map(\.externalID)
             + rows(BodyMeasurement.self).map(\.externalID)).sorted()
    }

    private var everything: HealthSamples {
        HealthSamples(
            sleep: [sleep(at(9, 23), at(10, 7)), sleep(at(5, 23), at(6, 7)), sleep(at(9, 14), at(9, 14, 30))],
            workouts: [workout(at(9, 8), at(9, 9))],
            daylight: [DaylightTotal(day: at(9), minutes: 40)],
            weights: [WeightSample(uuid: UUID(), date: at(9, 7), kg: 70, sourceName: "Scale")],
            pressures: [pressure(at(9, 8), 120, systolic: true), pressure(at(9, 8), 80, systolic: false)])
    }

    func testReimportCreatesNothingNew() async throws {
        fake.data = everything
        let importer = await connected()
        let first = try everyID()
        XCTAssertEqual(first.count, 7)
        await importer.importNow()
        XCTAssertEqual(try everyID(), first)
        XCTAssertEqual(importer.completedImports, 2)
        XCTAssertNil(importer.lastError)
    }

    func testHistoryStatus() async throws {
        fake.data = HealthSamples(sleep: [
            sleep(at(9, 23), at(10, 7)), sleep(at(8, 23), at(9, 7)), sleep(at(7, 23), at(8, 7))
        ])
        _ = await connected()
        XCTAssertEqual(try nights().map(\.status), [.confirmed, .suggested, .suggested])
        XCTAssertEqual(try nights().map(\.source), [.appleHealth, .appleHealth, .appleHealth])
    }

    func testDismissedStaysDismissed() async throws {
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 7))],
                                  workouts: [workout(at(9, 8), at(9, 9))])
        let importer = await connected()
        let night = try XCTUnwrap(nights().first)
        let activity = try XCTUnwrap(rows(ActivityEntry.self).first)
        night.status = .dismissed
        activity.status = .dismissed
        try container.mainContext.save()

        fake.data = HealthSamples(sleep: [sleep(at(9, 22, 30), at(10, 7, 30), .deep, oura)],
                                  workouts: [workout(at(9, 8, 5), at(9, 9, 10), oura)])
        await importer.importNow()

        XCTAssertEqual(try nights().count, 1)
        XCTAssertEqual(try rows(ActivityEntry.self).count, 1)
        XCTAssertEqual(night.asleepMinutes, 480)
        XCTAssertEqual(night.status, .dismissed)
        XCTAssertEqual(activity.durationMinutes, 60)
        XCTAssertEqual(activity.status, .dismissed)
    }

    func testSuggestedRowPicksUpLateData() async throws {
        fake.data = HealthSamples(sleep: [sleep(at(10, 3), at(10, 7))],
                                  daylight: [DaylightTotal(day: at(10), minutes: 10)])
        let importer = await connected()
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 7))],
                                  daylight: [DaylightTotal(day: at(10), minutes: 55)])
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.asleepMinutes), [480])
        XCTAssertEqual(try rows(SunlightEntry.self).map(\.minutes), [55])
    }

    func testConfirmedRowIsUntouched() async throws {
        fake.data = HealthSamples(sleep: [sleep(at(10, 3), at(10, 7))])
        let importer = await connected()
        try XCTUnwrap(nights().first).status = .confirmed
        try container.mainContext.save()
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 7))])
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.asleepMinutes), [240])
        XCTAssertEqual(try nights().map(\.status), [.confirmed])
    }

    func testManualEntryIsNotDuplicated() async throws {
        let context = container.mainContext
        context.insert(SleepEntry(start: at(9, 23, 30), end: at(10, 6, 30), asleepMinutes: 400))
        context.insert(ActivityEntry(kind: .run, start: at(9, 8), durationMinutes: 55))
        context.insert(SunlightEntry(day: at(9), minutes: 15, calendar: utc))
        try context.save()
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 7))],
                                  workouts: [workout(at(9, 8), at(9, 9))],
                                  daylight: [DaylightTotal(day: at(9), minutes: 40)])
        _ = await connected()
        XCTAssertEqual(try nights().map(\.asleepMinutes), [400])
        XCTAssertEqual(try rows(ActivityEntry.self).map(\.durationMinutes), [55])
        XCTAssertEqual(try rows(SunlightEntry.self).map(\.minutes), [15])
    }

    // MARK: - NUTRA-22: manual and imported nights for one date

    private func todayModel(failing: Bool = false) -> TodayViewModel {
        let model = TodayViewModel(settings: WellbeingSettings(defaults: defaults), registeredKinds: [.sleep],
                                   offers: [.sleep: SleepRules.offer],
                                   calendar: utc, now: { [unowned self] in self.now },
                                   save: { context in
                                       if failing { throw FakeError() }
                                       try context.save()
                                   })
        model.reload(context: container.mainContext)
        return model
    }

    private func acceptUsualNight(quality: Int? = nil) throws {
        let model = todayModel()
        model.accept(try XCTUnwrap(model.offers.first), quality: quality)
    }

    @discardableResult
    private func importMeasuredNight(wakeDay: Int = 10) async -> HealthImporter {
        fake.data = HealthSamples(sleep: [sleep(at(wakeDay - 1, 23, 42), at(wakeDay, 6, 51))])
        return await connected()
    }

    /// Nights the user sees or can still choose.
    private func live() throws -> [SleepEntry] {
        try nights().filter { $0.status != .dismissed }
    }

    private func save(_ entry: SleepEntry? = nil, start: Date, end: Date, quality: Int? = nil,
                      note: String = "") throws {
        try SleepRules.save(editing: entry, start: start, end: end, quality: quality, note: note,
                            context: container.mainContext, calendar: utc)
    }

    func testReplaceCardAsksAboutTheMeasuredTimes() async throws {
        try acceptUsualNight()
        await importMeasuredNight()
        let item = try XCTUnwrap(todayModel().suggestions.first)
        XCTAssertNotNil(item.replaces)
        let text = SleepRules.cardText(try XCTUnwrap(item.entry as? SleepEntry), replacing: true,
                                       locale: Locale(identifier: "en_US"), timeZone: utc.timeZone)
        XCTAssertTrue(text.hasPrefix("Health has 11:42"), text)
        XCTAssertTrue(text.contains(" to 6:51"), text)
        XCTAssertTrue(text.hasSuffix(". Replace?"), text)
        let logged = SleepRules.loggedText(try XCTUnwrap(item.replaces), locale: Locale(identifier: "en_US"),
                                           timeZone: utc.timeZone)
        XCTAssertTrue(logged.hasPrefix("You logged 11:00"), logged)
    }

    func testAcceptingReplacementKeepsTheRating() async throws {
        try acceptUsualNight(quality: 4)
        let importer = await importMeasuredNight()
        let model = todayModel()
        model.confirm(try XCTUnwrap(model.suggestions.first))

        XCTAssertEqual(try live().map(\.source), [.appleHealth])
        XCTAssertEqual(try live().map(\.status), [.confirmed])
        XCTAssertEqual(try live().map(\.quality), [4])
        XCTAssertEqual(try live().map(\.start), [at(9, 23, 42)])
        await importer.importNow()
        XCTAssertEqual(try live().map(\.source), [.appleHealth])
    }

    func testDismissingReplacementKeepsTheManualNight() async throws {
        try acceptUsualNight(quality: 2)
        let importer = await importMeasuredNight()
        let model = todayModel()
        model.dismiss(try XCTUnwrap(model.suggestions.first))
        await importer.importNow()

        XCTAssertEqual(try live().map(\.source), [.manual])
        XCTAssertEqual(try live().map(\.quality), [2])
        XCTAssertEqual(try live().map(\.start), [at(9, 23)])
        XCTAssertEqual(try nights().count, 2)
        XCTAssertTrue(todayModel().suggestions.isEmpty)
    }

    func testFailedReplacementChangesNothing() async throws {
        try acceptUsualNight(quality: 3)
        await importMeasuredNight()
        let model = todayModel(failing: true)
        model.confirm(try XCTUnwrap(model.suggestions.first))

        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(try nights().map(\.status), [.confirmed, .suggested])
        XCTAssertEqual(try nights().map(\.quality), [3, nil])
    }

    func testConfirmAllLeavesTheReplacementToTheUser() async throws {
        try acceptUsualNight()
        await importMeasuredNight()
        container.mainContext.insert(SleepEntry(start: at(10, 14), end: at(10, 15), asleepMinutes: 60,
                                                source: .appleHealth, externalID: "nap", status: .suggested))
        try container.mainContext.save()
        let model = todayModel()
        XCTAssertFalse(model.showsConfirmAll)
        model.confirmAll()
        XCTAssertEqual(try nights().filter { $0.source == .manual }.map(\.status), [.confirmed])
        XCTAssertEqual(model.suggestions.compactMap(\.replaces).count, 1)
    }

    func testOlderNightIsStillOnlySuggested() async throws {
        let model = todayModel()
        for _ in 0..<3 { model.goToPreviousDay() }
        model.accept(try XCTUnwrap(model.offers.first))
        await importMeasuredNight(wakeDay: 7)
        XCTAssertEqual(try nights().map(\.status), [.confirmed, .suggested])
    }

    func testMeasuredNightThatMissesTheUsualTimesIsAReplacement() async throws {
        try acceptUsualNight()
        fake.data = HealthSamples(sleep: [sleep(at(10, 7, 30), at(10, 11, 30))])
        _ = await connected()
        XCTAssertEqual(todayModel().suggestions.compactMap(\.replaces).count, 1)
    }

    func testHandEditedNightIsNeverReplaced() async throws {
        try acceptUsualNight()
        try save(try XCTUnwrap(nights().first), start: at(9, 22, 30), end: at(10, 7))
        await importMeasuredNight()
        XCTAssertEqual(try nights().map(\.start), [at(9, 22, 30)])
        XCTAssertEqual(try nights().map(\.status), [.confirmed])
    }

    func testRatingOrNoteAloneDoesNotCountAsAHandEdit() async throws {
        try acceptUsualNight()
        try save(try XCTUnwrap(nights().first), start: at(9, 23), end: at(10, 7), quality: 5, note: "ok")
        await importMeasuredNight()
        let model = todayModel()
        model.confirm(try XCTUnwrap(model.suggestions.first))
        XCTAssertEqual(try live().map(\.quality), [5])
        XCTAssertEqual(try live().map(\.note), ["ok"])
    }

    func testHandAddedNightAwayFromTheMeasuredTimesIsNotDuplicated() async throws {
        try save(start: at(10, 0), end: at(10, 4))
        fake.data = HealthSamples(sleep: [sleep(at(10, 4, 30), at(10, 10))])
        _ = await connected()
        XCTAssertEqual(try nights().map(\.source), [.manual])
    }

    func testHandAddedNightTakesTheDayFromAnImport() async throws {
        for decided in [EntryStatus.suggested, .confirmed] {
            let importer = await importMeasuredNight()
            try XCTUnwrap(nights().first { $0.source == .appleHealth }).status = decided
            try save(start: at(9, 22), end: at(10, 6))
            await importer.importNow()
            XCTAssertEqual(try live().map(\.source), [.manual], "\(decided)")
            try nights().forEach(container.mainContext.delete)
            try container.mainContext.save()
        }
    }

    func testHandAddedNightTakesTheDayFromTheUsualNight() async throws {
        try acceptUsualNight(quality: 4)
        try save(start: at(9, 22), end: at(10, 6))
        XCTAssertEqual(try live().map(\.start), [at(9, 22)])
        XCTAssertEqual(try live().map(\.quality), [4])
    }

    func testHandAddedNapLeavesTheNight() async throws {
        await importMeasuredNight()
        try save(start: at(10, 10), end: at(10, 11))
        XCTAssertEqual(try live().count, 2)
    }

    func testEditingTheReplacementSettlesTheDay() async throws {
        try acceptUsualNight(quality: 4)
        await importMeasuredNight()
        let imported = try XCTUnwrap(nights().first { $0.source == .appleHealth })
        try save(imported, start: imported.start, end: at(10, 7))
        XCTAssertEqual(try live().map(\.source), [.appleHealth])
        XCTAssertEqual(try live().map(\.quality), [4])
    }

    func testStaleOfferAfterAnImportStoresNothing() async throws {
        let model = todayModel()
        let offer = try XCTUnwrap(model.offers.first)
        await importMeasuredNight()
        model.accept(offer)
        XCTAssertEqual(try nights().map(\.source), [.appleHealth])
    }

    // MARK: Separate sleeps of one date

    private func entry(_ source: WellbeingSource) throws -> SleepEntry {
        try XCTUnwrap(nights().first { $0.source == source })
    }

    private func delete(_ entry: SleepEntry) throws {
        let model = todayModel()
        let item = (model.confirmed + model.suggestions).first { $0.id == entry.persistentModelID }
        model.delete(try XCTUnwrap(item))
        XCTAssertNil(model.errorMessage)
    }

    func testHandAddedDaytimeSleepLeavesTheMeasuredNight() async throws {
        let importer = await importMeasuredNight()
        try entry(.appleHealth).status = .confirmed
        try save(start: at(10, 13), end: at(10, 16, 30))
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.source), [.appleHealth, .manual])
        XCTAssertEqual(try nights().map(\.status), [.confirmed, .confirmed])
    }

    func testHandAddedDaytimeSleepDoesNotBlockTheMeasuredNight() async throws {
        try save(start: at(10, 8), end: at(10, 11, 30))
        await importMeasuredNight()
        XCTAssertEqual(try nights().map(\.source), [.appleHealth, .manual])
        XCTAssertEqual(try nights().map(\.status), [.suggested, .confirmed])
    }

    func testHandAddedDaytimeSleepLeavesTheUsualNight() async throws {
        try acceptUsualNight()
        try save(start: at(10, 13), end: at(10, 16, 30))
        XCTAssertEqual(try live().map(\.start), [at(9, 23), at(10, 13)])
    }

    func testDeletingTheHandEntryBringsTheMeasuredNightBack() async throws {
        for decided in [EntryStatus.suggested, .confirmed] {
            let importer = await importMeasuredNight()
            try entry(.appleHealth).status = decided
            try save(start: at(9, 22), end: at(10, 6))
            XCTAssertEqual(try live().map(\.source), [.manual])
            try delete(try entry(.manual))
            await importer.importNow()
            XCTAssertEqual(try nights().map(\.source), [.appleHealth], "\(decided)")
            XCTAssertEqual(try nights().map(\.status), [decided])
            try nights().forEach(container.mainContext.delete)
            try container.mainContext.save()
        }
    }

    func testDeletingOneOfTwoHandEntriesKeepsTheImportRetired() async throws {
        await importMeasuredNight()
        try save(start: at(9, 22), end: at(10, 6))
        try save(start: at(9, 23), end: at(10, 7))
        try delete(try XCTUnwrap(nights().first { $0.source == .manual && $0.start == at(9, 22) }))
        XCTAssertEqual(try live().map(\.start), [at(9, 23)])
        try delete(try entry(.manual))
        XCTAssertEqual(try live().map(\.source), [.appleHealth])
    }

    func testMovingTheHandEntryAwayBringsTheMeasuredNightBack() async throws {
        await importMeasuredNight()
        try save(start: at(9, 22), end: at(10, 6))
        try save(try entry(.manual), start: at(10, 13), end: at(10, 17))
        XCTAssertEqual(try live().map(\.source), [.appleHealth, .manual])
    }

    // MARK: A re-timed night

    func testShorteningTheUsualNightWithAReplacementPendingKeepsOneNight() async throws {
        try acceptUsualNight(quality: 4)
        let importer = await importMeasuredNight()
        try save(try entry(.manual), start: at(10, 5), end: at(10, 7), quality: 4)
        await importer.importNow()
        let model = todayModel()
        XCTAssertTrue(model.suggestions.isEmpty)
        model.confirmAll()
        XCTAssertEqual(try live().map(\.source), [.manual])
        XCTAssertEqual(try live().map(\.start), [at(10, 5)])
    }

    func testImportAfterShorteningTheUsualNightAddsNothing() async throws {
        try acceptUsualNight()
        try save(try XCTUnwrap(nights().first), start: at(10, 5), end: at(10, 7))
        await importMeasuredNight()
        XCTAssertEqual(try nights().map(\.source), [.manual])
    }

    func testShorteningAnImportedNightAddsNoSecondOne() async throws {
        let importer = await importMeasuredNight()
        try save(try entry(.appleHealth), start: at(10, 5), end: at(10, 6, 51))
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.start), [at(10, 5)])
    }

    func testShorteningTheReplacementRetiresTheUsualNight() async throws {
        try acceptUsualNight()
        await importMeasuredNight()
        try save(try entry(.appleHealth), start: at(10, 5), end: at(10, 6, 51))
        XCTAssertEqual(try live().map(\.source), [.appleHealth])
    }

    /// NUTRA-22: a one-tap "usual times" night must not hide the measured night.
    func testImportAfterOneTapNightIsSuggested() async throws {
        let model = TodayViewModel(settings: WellbeingSettings(defaults: defaults), registeredKinds: [.sleep],
                                   offers: [.sleep: SleepRules.offer],
                                   calendar: utc, now: { [unowned self] in self.now })
        model.reload(context: container.mainContext)
        model.accept(try XCTUnwrap(model.offers.first))
        XCTAssertEqual(try nights().map(\.start), [at(9, 23)])

        fake.data = HealthSamples(sleep: [sleep(at(9, 23, 42), at(10, 6, 51))])
        _ = await connected()

        let imported = try nights().filter { $0.source == .appleHealth }
        XCTAssertEqual(imported.map(\.status), [.suggested], "the measured night is not offered")
        XCTAssertEqual(imported.map(\.start), [at(9, 23, 42)])
        XCTAssertEqual(imported.map(\.end), [at(10, 6, 51)])
        // Nothing is replaced until the user chooses.
        XCTAssertEqual(try nights().filter { $0.source == .manual }.map(\.status), [.confirmed])
    }

    func testDisjointSegmentFromSecondSourceInLaterImportAddsNothing() async throws {
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 1))])
        let importer = await connected()
        let id = try XCTUnwrap(nights().first).externalID
        fake.data.sleep.append(sleep(at(10, 3), at(10, 7), .asleepUnspecified, oura))
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.externalID), [id])
        XCTAssertEqual(try nights().map(\.asleepMinutes), [240])
    }

    func testLaterSecondWorkoutSourceAddsNothing() async throws {
        let first = workout(at(9, 8), at(9, 8, 30))
        fake.data = HealthSamples(workouts: [first])
        let importer = await connected()
        fake.data = HealthSamples(workouts: [first, workout(at(9, 8), at(9, 8, 45), oura)])
        await importer.importNow()
        let stored = try rows(ActivityEntry.self)
        XCTAssertEqual(stored.map(\.externalID), ["hk:workout:\(first.uuid.uuidString)"])
        XCTAssertEqual(stored.map(\.durationMinutes), [45])
    }

    func testPreferredSourceChangeKeepsOneRow() async throws {
        fake.data = HealthSamples(sleep: [sleep(at(9, 23), at(10, 7)),
                                          sleep(at(9, 23), at(10, 6), .deep, oura)])
        let importer = await connected()
        XCTAssertEqual(importer.sleepSources, [watch: "Watch", oura: "Oura"])
        XCTAssertEqual(try nights().map(\.sourceName), ["Oura"])
        importer.setPreferredSleepSource(watch)
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.sourceName), ["Watch"])
        XCTAssertEqual(try nights().map(\.asleepMinutes), [480])
        XCTAssertEqual(makeImporter().preferredSleepSource, watch)
    }

    func testImportWindow() async throws {
        let importer = await connected()
        // 30 days before March 10 is February 8 (day -20), plus one day of buffer.
        XCTAssertEqual(fake.ranges.last?.from, at(-21))
        XCTAssertEqual(fake.ranges.last?.to, now)

        await importer.importNow()  // Nothing found so far: still the full history
        XCTAssertEqual(fake.ranges.last?.from, at(-21))

        fake.data = everything  // Every type found
        await importer.importNow()
        await importer.importNow()
        XCTAssertEqual(fake.ranges.last?.from, at(2))

        now = at(22, 12)  // A 12 day gap
        await importer.importNow()
        XCTAssertEqual(fake.ranges.last?.from, at(2))

        now = at(90, 12)
        await importer.importNow()
        XCTAssertEqual(fake.ranges.last?.from, at(59))
    }

    func testTypeFirstSeenLaterIsBackfilled() async throws {
        fake.data = HealthSamples(weights: [WeightSample(uuid: UUID(), date: at(9, 7), kg: 70, sourceName: "Scale")])
        let importer = await connected()
        // Sleep access is granted afterwards; weight has been found, so it looks back a week only.
        fake.data.sleep = [sleep(at(-11, 23), at(-10, 7))]
        fake.data.weights.append(WeightSample(uuid: UUID(), date: at(-10, 7), kg: 71, sourceName: "Scale"))
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.end), [at(-10, 7)])
        XCTAssertEqual(try rows(BodyMeasurement.self).map(\.weightKg), [70])
    }

    /// Imports an evening sleep at 21:45, decides on it, then imports it again with the night.
    private func dozeThenNight(_ doze: SleepSample, _ status: EntryStatus) async throws -> [SleepEntry] {
        now = at(9, 21, 45)
        fake.data = HealthSamples(sleep: [doze])
        let importer = await connected()
        try XCTUnwrap(nights().first).status = status
        try container.mainContext.save()

        now = at(10, 8)
        fake.data.sleep.append(sleep(at(9, 23), at(10, 7)))
        await importer.importNow()
        await importer.importNow()  // And again: nothing more appears
        return try nights()
    }

    func testDismissedEveningDozeDoesNotHideTheNight() async throws {
        let stored = try await dozeThenNight(sleep(at(9, 20), at(9, 20, 45), .core), .dismissed)
        XCTAssertEqual(stored.map(\.asleepMinutes), [45, 480])
        XCTAssertEqual(stored.map(\.status), [.dismissed, .suggested])
    }

    func testConfirmedEveningDozeDoesNotHideTheNight() async throws {
        let stored = try await dozeThenNight(sleep(at(9, 20), at(9, 20, 45), .core), .confirmed)
        XCTAssertEqual(stored.map(\.asleepMinutes), [45, 480])
        XCTAssertEqual(stored.map(\.status), [.confirmed, .suggested])
    }

    /// Too close to bedtime to stay a nap: the night takes it in, but is still stored.
    func testDecidedDozeJustBeforeBedDoesNotHideTheNight() async throws {
        let stored = try await dozeThenNight(sleep(at(9, 21), at(9, 21, 30)), .dismissed)
        XCTAssertEqual(stored.map(\.asleepMinutes), [30, 510])
        XCTAssertEqual(stored.map(\.status), [.dismissed, .suggested])
    }

    func testSuggestedDozeBecomesPartOfTheNight() async throws {
        let stored = try await dozeThenNight(sleep(at(9, 21), at(9, 21, 30)), .suggested)
        XCTAssertEqual(stored.map(\.asleepMinutes), [510])
    }

    /// A short start of a night already filed under the night's own ID.
    func testDecidedStartOfNightDoesNotHideTheWholeNight() async throws {
        now = at(10, 0, 40)
        fake.data = HealthSamples(sleep: [sleep(at(9, 23, 30), at(10, 0, 30))])
        let importer = await connected()
        try XCTUnwrap(nights().first).status = .confirmed
        try container.mainContext.save()

        now = at(10, 8)
        fake.data = HealthSamples(sleep: [sleep(at(9, 23, 30), at(10, 7))])
        await importer.importNow()
        await importer.importNow()
        XCTAssertEqual(try nights().map(\.asleepMinutes).sorted(), [60, 450])
        XCTAssertEqual(Set(try nights().map(\.externalID)).count, 2)
    }

    func testDaysBeforeTheWindowAreNotStored() async throws {
        fake.data = HealthSamples(daylight: [DaylightTotal(day: at(-21), minutes: 20),
                                             DaylightTotal(day: at(-20), minutes: 20)])
        _ = await connected()
        XCTAssertEqual(try rows(SunlightEntry.self).map(\.day), [at(-20)])
    }

    private func zone(_ name: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: name)!
        return calendar
    }

    private func march(_ day: Int, _ hour: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    /// Daylight for March 5-9, 50 to 90 minutes, as the calendar asking would sum it.
    private func daylightByDay(_ calendar: Calendar) -> [DaylightTotal] {
        (5...9).map { DaylightTotal(day: march($0, in: calendar), minutes: Double($0 * 10)) }
    }

    /// Imports at home, then again after a change of time zone, and expects the same rows.
    private func assertTravelAddsNothing(from home: String, to away: String,
                                         file: StaticString = #filePath, line: UInt = #line) async throws {
        let origin = zone(home)
        let destination = zone(away)
        container = try WellbeingContainerFactory.make(inMemory: true)
        defaults.removePersistentDomain(forName: suite)
        func time(_ day: Int, _ hour: Int) -> Date { march(day, hour, in: origin) }
        fake.data = HealthSamples(
            sleep: [sleep(time(5, 23), time(6, 7)), sleep(time(8, 23), time(9, 7)),
                    sleep(time(9, 14), time(9, 14).addingTimeInterval(1800))],
            workouts: [workout(time(9, 8), time(9, 9))],
            weights: [WeightSample(uuid: UUID(), date: time(9, 7), kg: 70, sourceName: "Scale")],
            pressures: [pressure(time(9, 8), 120, systolic: true), pressure(time(9, 8), 80, systolic: false)])
        fake.daylight = { [unowned self] in self.daylightByDay($0) }
        now = time(10, 12)
        func importIn(_ calendar: Calendar) async {
            await HealthImporter(source: fake, container: container, defaults: defaults, calendar: calendar,
                                 now: { [unowned self] in self.now }).connect()
        }
        await importIn(origin)
        let first = try everyID()
        XCTAssertEqual(first.count, 11, "\(home)", file: file, line: line)

        await importIn(destination)
        await importIn(destination)

        let trip = "\(home) to \(away)"
        XCTAssertEqual(try everyID(), first, trip, file: file, line: line)
        let sunlight = try rows(SunlightEntry.self).sorted { $0.externalID < $1.externalID }
        XCTAssertEqual(sunlight.map(\.externalID), (5...9).map { "hk:daylight:2026-03-0\($0)" },
                       trip, file: file, line: line)
        XCTAssertEqual(sunlight.map(\.minutes), [50, 60, 70, 80, 90], trip, file: file, line: line)
    }

    func testReimportAfterTravelCreatesNothingNew() async throws {
        try await assertTravelAddsNothing(from: "America/New_York", to: "America/Los_Angeles")
        try await assertTravelAddsNothing(from: "America/Los_Angeles", to: "America/New_York")
        // More than 12 hours apart, both ways, and across the date line.
        try await assertTravelAddsNothing(from: "Asia/Tokyo", to: "America/Los_Angeles")
        try await assertTravelAddsNothing(from: "America/Los_Angeles", to: "Asia/Tokyo")
        try await assertTravelAddsNothing(from: "Pacific/Auckland", to: "Pacific/Honolulu")
        try await assertTravelAddsNothing(from: "Pacific/Honolulu", to: "Pacific/Auckland")
    }

    /// A manual entry has no ID to read its date from: the nearest midnight stands for it.
    func testManualSunlightStillCountsAfterTravel() async throws {
        for (home, away) in [("America/New_York", "America/Los_Angeles"),
                             ("America/Los_Angeles", "America/New_York")] {
            container = try WellbeingContainerFactory.make(inMemory: true)
            defaults.removePersistentDomain(forName: suite)
            let origin = zone(home)
            let destination = zone(away)
            container.mainContext.insert(SunlightEntry(day: march(8, in: origin), minutes: 15, calendar: origin))
            try container.mainContext.save()
            fake.daylight = { [unowned self] in self.daylightByDay($0) }
            now = march(10, 12, in: destination)
            await HealthImporter(source: fake, container: container, defaults: defaults, calendar: destination,
                                 now: { [unowned self] in self.now }).connect()
            let stored = try rows(SunlightEntry.self)
            XCTAssertEqual(stored.map(\.minutes).sorted(), [15, 50, 60, 70, 90], "\(home) to \(away)")
        }
    }

    /// A calendar change rewrites the date in an ID; the stored instant still matches.
    func testReimportAfterCalendarChangeCreatesNothingNew() async throws {
        fake.daylight = { [unowned self] in self.daylightByDay($0) }
        _ = await connected()
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = utc.timeZone
        await HealthImporter(source: fake, container: container, defaults: defaults, calendar: buddhist,
                             now: { [unowned self] in self.now }).importNow()
        XCTAssertEqual(try rows(SunlightEntry.self).count, 5)
    }

    func testUnavailableNotConnectedAndFailing() async throws {
        fake.data = everything
        fake.isAvailable = false
        let unavailable = await connected()
        await unavailable.importNow()
        XCTAssertEqual(fake.accessRequests, 0)

        fake.isAvailable = true
        await makeImporter().importNow()
        XCTAssertTrue(fake.ranges.isEmpty)
        XCTAssertTrue(try everyID().isEmpty)

        fake.data = HealthSamples()
        let importer = await connected()
        XCTAssertTrue(importer.nothingFound)
        XCTAssertNil(importer.lastError)
        XCTAssertEqual(importer.lastImport, now)

        fake.error = FakeError()
        now = at(11, 12)
        await importer.importNow()
        XCTAssertNotNil(importer.lastError)
        XCTAssertEqual(importer.lastImport, at(10, 12))
    }

    func testConcurrentImportsRunOnce() async throws {
        fake.data = everything
        let importer = await connected()
        fake.ranges = []
        async let one: Void = importer.importNow()
        async let two: Void = importer.importNow()
        _ = await (one, two)
        XCTAssertEqual(fake.ranges.count, 1)
        XCTAssertEqual(try everyID().count, 7)
    }

    func testImportWritesOnlyToItsContainer() async throws {
        let lab = try WellbeingContainerFactory.make(inMemory: true)
        fake.data = everything
        _ = await connected()
        XCTAssertEqual(try rows(SleepEntry.self).count, 3)
        XCTAssertTrue(try rows(SleepEntry.self, in: lab).isEmpty)
        XCTAssertTrue(try rows(ActivityEntry.self, in: lab).isEmpty)
    }
}
