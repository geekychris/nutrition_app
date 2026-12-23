import XCTest
import SwiftData
import SQLite3

// Like NutritionTrackerTests.swift, the sources under test are compiled into the bundle.

private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

private var newYork: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}

private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
                  in calendar: Calendar = utc) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day,
                                       hour: hour, minute: minute, second: second))!
}

private func makeStore(_ calendar: Calendar = utc) throws -> WellbeingStore {
    let container = try WellbeingContainerFactory.make(inMemory: true)
    return WellbeingStore(context: ModelContext(container), calendar: calendar)
}

private func suggestion(_ externalID: String, asleep: Int) -> SleepEntry {
    SleepEntry(start: date(3, 1, 23), end: date(3, 2, 7), asleepMinutes: asleep,
               source: .appleHealth, sourceName: "Oura", externalID: externalID, status: .suggested)
}

final class WellbeingModelTests: XCTestCase {
    func testInsertFetchDeleteSleep() throws {
        let store = try makeStore()
        try store.save(SleepEntry(start: date(3, 1, 23), end: date(3, 2, 7), asleepMinutes: 450,
                                  quality: 4, note: "ok"))
        let entry = try XCTUnwrap(store.sleep(on: date(3, 2)).first)
        XCTAssertEqual(entry.start, date(3, 1, 23))
        XCTAssertEqual(entry.end, date(3, 2, 7))
        XCTAssertEqual(entry.asleepMinutes, 450)
        XCTAssertEqual(entry.quality, 4)
        XCTAssertEqual(entry.note, "ok")
        try store.delete(entry)
        XCTAssertTrue(try store.sleep(on: date(3, 2)).isEmpty)
    }

    func testInsertFetchDeleteActivity() throws {
        let store = try makeStore()
        try store.save(ActivityEntry(kind: .swim, start: date(3, 2, 8), durationMinutes: 30))
        let entry = try XCTUnwrap(store.activities(on: date(3, 2)).first)
        XCTAssertEqual(entry.kind, .swim)
        XCTAssertEqual(entry.kindRaw, "swim")
        XCTAssertEqual(entry.durationMinutes, 30)
        XCTAssertNil(entry.intensity)
        try store.delete(entry)
        XCTAssertTrue(try store.activities(on: date(3, 2)).isEmpty)
    }

    func testInsertFetchDeleteSunlight() throws {
        let store = try makeStore()
        try store.save(SunlightEntry(day: date(3, 2, 15), minutes: 25, calendar: utc))
        let entry = try XCTUnwrap(store.sunlight(on: date(3, 2)).first)
        XCTAssertEqual(entry.day, date(3, 2))
        XCTAssertEqual(entry.minutes, 25)
        try store.delete(entry)
        XCTAssertTrue(try store.sunlight(on: date(3, 2)).isEmpty)
    }

    func testInsertFetchDeleteStress() throws {
        let store = try makeStore()
        try store.save(StressEntry(day: date(3, 2, 15), level: 5, note: "deadline", calendar: utc))
        let entry = try XCTUnwrap(store.stress(on: date(3, 2)).first)
        XCTAssertEqual(entry.day, date(3, 2))
        XCTAssertEqual(entry.level, 5)
        XCTAssertEqual(entry.note, "deadline")
        try store.delete(entry)
        XCTAssertTrue(try store.stress(on: date(3, 2)).isEmpty)
    }

    func testInsertFetchDeleteBodyMeasurement() throws {
        let store = try makeStore()
        try store.save(BodyMeasurement(kind: .weight, timestamp: date(3, 2, 7), weightKg: 70.5))
        try store.save(BodyMeasurement(kind: .bloodPressure, timestamp: date(3, 2, 8),
                                       systolic: 120, diastolic: 80))
        let entries = try store.measurements(on: date(3, 2))
        XCTAssertEqual(entries.map(\.kind), [.weight, .bloodPressure])
        XCTAssertEqual(entries[0].weightKg, 70.5)
        XCTAssertNil(entries[0].systolic)
        XCTAssertNil(entries[1].weightKg)
        XCTAssertEqual(entries[1].systolic, 120)
        XCTAssertEqual(entries[1].diastolic, 80)
        for entry in entries { try store.delete(entry) }
        XCTAssertTrue(try store.measurements(on: date(3, 2)).isEmpty)
    }

    func testDefaultsAndRawStrings() {
        let entry = StressEntry(day: date(3, 2), level: 2)
        XCTAssertEqual(entry.source, .manual)
        XCTAssertEqual(entry.status, .confirmed)
        XCTAssertEqual(entry.sourceRaw, "manual")
        XCTAssertEqual(entry.statusRaw, "confirmed")
        XCTAssertEqual(entry.sourceName, "")
        XCTAssertEqual(entry.externalID, "")
        entry.source = .appleHealth
        entry.status = .dismissed
        XCTAssertEqual(entry.sourceRaw, "appleHealth")
        XCTAssertEqual(entry.statusRaw, "dismissed")

        entry.sourceRaw = "future"
        entry.statusRaw = "future"
        XCTAssertEqual(entry.source, .manual)
        XCTAssertEqual(entry.status, .suggested)
        let activity = ActivityEntry(kind: .run, start: date(3, 2), durationMinutes: 1)
        activity.kindRaw = "future"
        XCTAssertEqual(activity.kind, .other)
    }
}

final class WellbeingDayTests: XCTestCase {
    func testSleepCrossingMidnightBelongsToWakeDay() throws {
        let store = try makeStore()
        try store.save(SleepEntry(start: date(3, 2, 23), end: date(3, 3, 7), asleepMinutes: 440))
        XCTAssertEqual(try store.sleep(on: date(3, 3, 18)).count, 1)
        XCTAssertTrue(try store.sleep(on: date(3, 2)).isEmpty)
    }

    func testNapStaysOnItsOwnDay() throws {
        let nap = SleepEntry(start: date(3, 2, 13), end: date(3, 2, 14), asleepMinutes: 50)
        XCTAssertEqual(nap.day(in: utc), date(3, 2))
    }

    func testWakeDayFollowsTheCalendarAcrossDST() throws {
        // US clocks jump forward on 8 March 2026, so that day is 23 hours long.
        let store = try makeStore(newYork)
        let end = date(3, 8, 23, 30, in: newYork)
        try store.save(SleepEntry(start: date(3, 8, 22, in: newYork), end: end, asleepMinutes: 80))
        XCTAssertEqual(WellbeingDay.forSleep(end: end, calendar: newYork), date(3, 8, in: newYork))
        XCTAssertEqual(WellbeingDay.forSleep(end: end, calendar: utc), date(3, 9))
        XCTAssertEqual(try store.sleep(on: date(3, 8, in: newYork)).count, 1)
        XCTAssertTrue(try store.sleep(on: date(3, 9, in: newYork)).isEmpty)
    }

    func testFetchByDayBoundaries() throws {
        let store = try makeStore()
        for start in [date(3, 1, 23, 59, 59), date(3, 2), date(3, 2, 23, 59, 59), date(3, 3)] {
            try store.save(ActivityEntry(kind: .walk, start: start, durationMinutes: 1))
        }
        XCTAssertEqual(try store.activities(on: date(3, 2, 12)).map(\.start),
                       [date(3, 2), date(3, 2, 23, 59, 59)])
    }
}

final class WellbeingUpsertTests: XCTestCase {
    private func all(_ store: WellbeingStore) throws -> [SleepEntry] {
        try store.context.fetch(FetchDescriptor<SleepEntry>())
    }

    func testUpsertInsertsAsSuggestion() throws {
        let store = try makeStore()
        let entry = suggestion("a", asleep: 400)
        entry.status = .confirmed
        XCTAssertEqual(try store.upsertSuggestion(entry), .inserted)
        XCTAssertEqual(try all(store).map(\.status), [.suggested])
    }

    func testUpsertInsertsWithGivenStatus() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.upsertSuggestion(suggestion("a", asleep: 400), status: .confirmed), .inserted)
        XCTAssertEqual(try all(store).map(\.status), [.confirmed])
        XCTAssertEqual(try store.upsertSuggestion(suggestion("a", asleep: 500), status: .suggested), .skipped)
        XCTAssertEqual(try all(store).map(\.status), [.confirmed])
    }

    func testUpsertDedupesOnExternalID() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.upsertSuggestion(suggestion("a", asleep: 400)), .inserted)
        let id = try XCTUnwrap(all(store).first).id
        XCTAssertEqual(try store.upsertSuggestion(suggestion("a", asleep: 420)), .updated)
        XCTAssertEqual(try store.upsertSuggestion(suggestion("b", asleep: 100)), .inserted)
        let rows = try all(store)
        XCTAssertEqual(rows.count, 2)
        let updated = try XCTUnwrap(rows.first { $0.externalID == "a" })
        XCTAssertEqual(updated.asleepMinutes, 420)
        XCTAssertEqual(updated.id, id)
    }

    func testUpsertCopiesStressEvidenceOnlyWhileSuggested() throws {
        let store = try makeStore()
        func entry(_ evidence: String) -> StressEntry {
            StressEntry(day: Date(), level: 4, evidence: evidence, externalID: "s", status: .suggested)
        }
        try store.upsertSuggestion(entry("first"))
        try store.upsertSuggestion(entry("second"))
        let row = try XCTUnwrap(store.context.fetch(FetchDescriptor<StressEntry>()).first)
        XCTAssertEqual(row.evidence, "second")
        row.status = .confirmed
        try store.save(row)
        try store.upsertSuggestion(entry("third"))
        XCTAssertEqual(row.evidence, "second")
    }

    func testUpsertNeverOverwritesConfirmed() throws {
        try assertProtected(.confirmed)
    }

    func testUpsertNeverOverwritesDismissed() throws {
        try assertProtected(.dismissed)
    }

    private func assertProtected(_ status: EntryStatus) throws {
        let store = try makeStore()
        try store.upsertSuggestion(suggestion("a", asleep: 400))
        let existing = try XCTUnwrap(all(store).first)
        existing.status = status
        try store.save(existing)

        XCTAssertEqual(try store.upsertSuggestion(suggestion("a", asleep: 999)), .skipped)
        try store.context.save()
        let rows = try all(store)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.asleepMinutes, 400)
        XCTAssertEqual(rows.first?.status, status)
    }

    func testUpsertWithEmptyExternalIDDoesNotDedupe() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.upsertSuggestion(suggestion("", asleep: 1)), .inserted)
        XCTAssertEqual(try store.upsertSuggestion(suggestion("", asleep: 2)), .inserted)
        XCTAssertEqual(try all(store).count, 2)
    }

    func testUpsertUpdatesEveryModelType() throws {
        let store = try makeStore()
        let day = date(3, 2)
        func twice<E: WellbeingEntry>(_ make: (Int) -> E) throws {
            XCTAssertEqual(try store.upsertSuggestion(make(1)), .inserted)
            XCTAssertEqual(try store.upsertSuggestion(make(2)), .updated)
        }
        try twice { ActivityEntry(kind: .run, start: day, durationMinutes: $0, externalID: "x") }
        try twice { SunlightEntry(day: day, minutes: $0, externalID: "x", calendar: utc) }
        try twice { StressEntry(day: day, level: $0, externalID: "x", calendar: utc) }
        try twice { BodyMeasurement(kind: .weight, timestamp: day, weightKg: Double($0), externalID: "x") }
        XCTAssertEqual(try store.activities(on: day).map(\.durationMinutes), [2])
        XCTAssertEqual(try store.sunlight(on: day).map(\.minutes), [2])
        XCTAssertEqual(try store.stress(on: day).map(\.level), [2])
        XCTAssertEqual(try store.measurements(on: day).map(\.weightKg), [2])
    }
}

final class WellbeingStoreFileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private var mealsURL: URL { directory.appendingPathComponent("meals.store") }
    private var wellbeingURL: URL { directory.appendingPathComponent("wellbeing.store") }

    /// Writes a store the way the app did before well-being data existed.
    private func writeOldMealsStore() throws {
        let schema = Schema([Meal.self, FoodItem.self, Drink.self])
        let config = ModelConfiguration(schema: schema, url: mealsURL, cloudKitDatabase: .none)
        let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
        let nutrition = NutritionInfo(carbohydrates: 1, protein: 2, calories: 3)
        context.insert(Meal(
            name: "Lunch",
            foods: [FoodItem(name: "Rice", weight: 100, nutrition: nutrition)],
            drinks: [Drink(name: "Juice", volume: 200, nutrition: nutrition, isAlcoholic: false)],
            photoData: Data([1, 2, 3])
        ))
        try context.save()
    }

    private func openBothStores() throws -> ModelContext {
        // CloudKit is off for the meals store here: the test bundle has no iCloud entitlement.
        ModelContext(try WellbeingContainerFactory.make(
            mealsURL: mealsURL, wellbeingURL: wellbeingURL, mealsCloudKit: .none))
    }

    func testMealsStoreOpensAfterAddingWellbeing() throws {
        try writeOldMealsStore()

        let context = try openBothStores()
        let meals = try context.fetch(FetchDescriptor<Meal>())
        XCTAssertEqual(meals.map(\.name), ["Lunch"])
        XCTAssertEqual(meals.first?.foods?.map(\.name), ["Rice"])
        XCTAssertEqual(meals.first?.drinks?.map(\.name), ["Juice"])
        XCTAssertEqual(meals.first?.photoData, Data([1, 2, 3]))

        let store = WellbeingStore(context: context, calendar: utc)
        try store.save(SunlightEntry(day: date(3, 2), minutes: 10, calendar: utc))
        context.insert(Meal(name: "Dinner"))
        try context.save()

        let reopened = try openBothStores()
        XCTAssertEqual(try reopened.fetchCount(FetchDescriptor<Meal>()), 2)
        XCTAssertEqual(try reopened.fetchCount(FetchDescriptor<SunlightEntry>()), 1)
    }

    /// Core Data may create empty tables for the other store's entities, so check rows.
    func testRowsGoOnlyToTheirOwnStoreFile() throws {
        let context = try openBothStores()
        context.insert(Meal(name: "Lunch"))
        context.insert(SunlightEntry(day: date(3, 2), minutes: 10))
        try context.save()

        XCTAssertEqual(try rowCount("ZMEAL", in: mealsURL), 1)
        XCTAssertEqual(try rowCount("ZSUNLIGHTENTRY", in: mealsURL), 0)
        XCTAssertEqual(try rowCount("ZSUNLIGHTENTRY", in: wellbeingURL), 1)
        XCTAssertEqual(try rowCount("ZMEAL", in: wellbeingURL), 0)
    }

    func testDefaultStoreFilesAndCloudKitSettings() {
        let oldSchema = Schema([Meal.self, FoodItem.self, Drink.self])
        let old = ModelConfiguration(schema: oldSchema, isStoredInMemoryOnly: false,
                                     cloudKitDatabase: .automatic)
        let meals = WellbeingContainerFactory.mealsConfiguration()
        let wellbeing = WellbeingContainerFactory.wellbeingConfiguration()
        XCTAssertEqual(meals.url, old.url)
        XCTAssertEqual(meals.url.lastPathComponent, "default.store")
        XCTAssertEqual(wellbeing.name, "Wellbeing")
        XCTAssertEqual(wellbeing.url.lastPathComponent, "Wellbeing.store")
        // CloudKitDatabase is not Equatable.
        let local = String(describing: WellbeingStoreConfig.cloudKitDatabase)
        XCTAssertEqual(local, String(describing: ModelConfiguration.CloudKitDatabase.none))
        XCTAssertNotEqual(local, String(describing: ModelConfiguration.CloudKitDatabase.automatic))
    }

    /// Rows in the table, or 0 if the file has no such table.
    private func rowCount(_ table: String, in url: URL) throws -> Int {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table)", -1, &statement, nil) == SQLITE_OK else {
            return 0
        }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        return Int(sqlite3_column_int(statement, 0))
    }
}
