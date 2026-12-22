import XCTest
import SwiftData
import SwiftUI
import SQLite3

// These tests compile Models, SettingsManager, DataManager and NutritionDatabase
// straight into the test bundle (no host app), so no @testable import is needed.

private func makeContext() throws -> ModelContext {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: Meal.self, FoodItem.self, Drink.self, configurations: config)
    return ModelContext(container)
}

private let cal = Calendar.current

private func day(_ offset: Int, hour: Int = 12) -> Date {
    let start = cal.startOfDay(for: Date())
    let d = cal.date(byAdding: .day, value: offset, to: start)!
    return cal.date(byAdding: .hour, value: hour, to: d)!
}

private func nut(_ c: Double, _ p: Double, _ k: Double) -> NutritionInfo {
    NutritionInfo(carbohydrates: c, protein: p, calories: k)
}

final class NutritionInfoTests: XCTestCase {
    func testAdditionSumsEveryField() {
        let sum = nut(10, 2, 100) + nut(5, 3, 50)
        XCTAssertEqual(sum, nut(15, 5, 150))
        XCTAssertEqual(sum + .zero, sum)
        XCTAssertEqual(NutritionInfo.zero, nut(0, 0, 0))
    }
}

final class MealTotalsTests: XCTestCase {
    func testMealTotalSumsFoodsAndDrinks() {
        let meal = Meal(
            name: "Lunch",
            foods: [FoodItem(name: "Rice", weight: 100, nutrition: nut(28, 2.5, 130)),
                    FoodItem(name: "Egg", weight: 50, nutrition: nut(0.5, 6, 70))],
            drinks: [Drink(name: "Juice", volume: 200, nutrition: nut(20, 1, 90), isAlcoholic: false)]
        )
        XCTAssertEqual(meal.totalNutrition, nut(48.5, 9.5, 290))
        XCTAssertEqual(Meal(name: "Empty").totalNutrition, .zero)
    }

    func testIsIncompleteOnlyWhenPhotoAndNoItems() {
        let photo = Data([1, 2, 3])
        XCTAssertTrue(Meal(name: "a", photoData: photo).isIncomplete)
        let withFood = Meal(name: "b", foods: [FoodItem(name: "x", weight: 1, nutrition: .zero)], photoData: photo)
        XCTAssertFalse(withFood.isIncomplete)
        XCTAssertFalse(Meal(name: "c").isIncomplete)
    }
}

final class DailySummaryTests: XCTestCase {
    func testTotalAcrossMeals() {
        let m1 = Meal(name: "a", foods: [FoodItem(name: "x", weight: 1, nutrition: nut(1, 2, 3))])
        let m2 = Meal(name: "b", drinks: [Drink(name: "y", volume: 1, nutrition: nut(10, 20, 30), isAlcoholic: true)])
        let summary = DailySummary(date: Date(), dateString: "today", meals: [m1, m2])
        XCTAssertEqual(summary.totalNutrition, nut(11, 22, 33))
    }
}

final class SettingsManagerTests: XCTestCase {
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: "measurementUnit")
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: "measurementUnit") }
        else { UserDefaults.standard.removeObject(forKey: "measurementUnit") }
        super.tearDown()
    }

    func testGramOunceRoundTrip() {
        let s = SettingsManager()
        XCTAssertEqual(s.gramsToOunces(100), 3.5274, accuracy: 1e-9)
        XCTAssertEqual(s.ouncesToGrams(s.gramsToOunces(123.4)), 123.4, accuracy: 1e-9)
    }

    func testMlFluidOunceRoundTrip() {
        let s = SettingsManager()
        XCTAssertEqual(s.mlToFluidOunces(250), 8.4535, accuracy: 1e-9)
        XCTAssertEqual(s.fluidOuncesToMl(s.mlToFluidOunces(250)), 250, accuracy: 1e-9)
    }

    func testFormatWeightMetricVsImperial() {
        let s = SettingsManager()
        s.measurementUnit = .metric
        XCTAssertEqual(s.formatWeightWithUnit(100), "100.0 g")
        XCTAssertEqual(s.formatVolumeWithUnit(250), "250 ml")
        s.measurementUnit = .imperial
        XCTAssertEqual(s.formatWeightWithUnit(100), "3.53 oz")
        XCTAssertEqual(s.formatVolumeWithUnit(250), "8.5 fl oz")
        XCTAssertEqual(s.formatNutritionalWeight(12.34), "12.3")
    }
}

final class DataManagerTests: XCTestCase {
    func testDailySummariesGroupByDaySortedNewestFirst() throws {
        let dm = DataManager(modelContext: try makeContext())
        let meals = [
            Meal(name: "d0-late", timestamp: day(0, hour: 18)),
            Meal(name: "d-2", timestamp: day(-2)),
            Meal(name: "d0-early", timestamp: day(0, hour: 8)),
            Meal(name: "d-1", timestamp: day(-1)),
        ]
        let summaries = dm.getDailySummaries(meals: meals)
        XCTAssertEqual(summaries.count, 3)
        XCTAssertEqual(summaries.map { cal.startOfDay(for: $0.date) },
                       [day(0), day(-1), day(-2)].map { cal.startOfDay(for: $0) })
        XCTAssertEqual(summaries[0].meals.map(\.name), ["d0-early", "d0-late"])
    }

    func testWeeklySummariesCountAndTotals() throws {
        let dm = DataManager(modelContext: try makeContext())
        let meal = Meal(name: "now", foods: [FoodItem(name: "x", weight: 1, nutrition: nut(1, 2, 300))],
                        timestamp: Date())
        let weekly = dm.getWeeklySummaries(meals: [meal], weeks: 4)
        XCTAssertEqual(weekly.count, 4)
        XCTAssertEqual(weekly.map(\.weekStart), weekly.map(\.weekStart).sorted())
        XCTAssertEqual(weekly.last?.nutrition, nut(1, 2, 300))
        XCTAssertTrue(weekly.dropLast().allSatisfy { $0.nutrition == .zero })
    }

    func testAddAndDeleteMealPersists() throws {
        let ctx = try makeContext()
        let dm = DataManager(modelContext: ctx)
        let meal = Meal(name: "m", foods: [FoodItem(name: "f", weight: 1, nutrition: .zero)])
        dm.addMeal(meal)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Meal>()).count, 1)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<FoodItem>()).count, 1)
        dm.deleteMeal(meal)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Meal>()).count, 0)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<FoodItem>()).count, 0)
    }
}

final class NutritionDatabaseTests: XCTestCase {
    func testSearchFoodsCaseInsensitiveAndEmptyReturnsAll() throws {
        let db = NutritionDatabase()
        XCTAssertFalse(db.foods.isEmpty)
        XCTAssertEqual(db.searchFoods("").count, db.foods.count)
        let name = try XCTUnwrap(db.foods.first?.name)
        XCTAssertTrue(db.searchFoods(name.uppercased()).contains { $0.name == name })
        XCTAssertTrue(db.searchFoods("zzzz-no-such-food-zzzz").isEmpty)
    }

    func testSearchDrinksFiltersByName() {
        let db = drinkDB
        XCTAssertEqual(db.searchDrinks("").count, db.drinks.count)
        let hits = db.searchDrinks("mojito")
        XCTAssertEqual(hits.first?.name, "Mojito")
        XCTAssertTrue(hits[0].isAlcoholic)
        XCTAssertTrue(db.searchDrinks("zzzz-no-such-drink-zzzz").isEmpty)
    }
}

// MARK: - Caffeine and drink times (NUTRA-11)

private func drink(_ name: String = "d", at time: Date = Date(), caffeine: Double? = nil) -> Drink {
    Drink(name: name, volume: 100, nutrition: .zero, isAlcoholic: false, timestamp: time, caffeineMg: caffeine)
}

private let drinkDB = NutritionDatabase(bundle: Bundle(for: CaffeineTests.self))

private func template(_ name: String) throws -> DrinkTemplate {
    try XCTUnwrap(drinkDB.drinks.first { $0.name == name }, name)
}

final class CaffeineTests: XCTestCase {
    func testCaffeineScalesWithVolume() throws {
        XCTAssertEqual(try template("Coffee (Black)").caffeineMg(forVolumeMl: 250), 100)
        XCTAssertEqual(try XCTUnwrap(template("Espresso").caffeineMg(forVolumeMl: 30)), 63, accuracy: 1e-9)
        XCTAssertNil(try template("Protein Shake").caffeineMg(forVolumeMl: 250))
        XCTAssertEqual(try template("Water").caffeineMg(forVolumeMl: 250), 0)
    }

    func testTemplateCaffeineValues() throws {
        let expected: [String: Double] = [
            "Coffee (Black)": 40, "Espresso": 210, "Latte": 36, "Decaf Coffee": 1,
            "Tea (Unsweetened)": 20, "Green Tea": 12, "Coca-Cola": 10, "Diet Cola": 13, "Energy Drink": 32,
        ]
        for (name, mg) in expected {
            XCTAssertEqual(try template(name).caffeineMgPer100ml, mg, name)
        }
        let none = ["Beer (Regular)", "Beer (Light)", "Wine (Red)", "Wine (White)", "Vodka", "Whiskey",
                    "Rum", "Gin", "Tequila", "Margarita", "Mojito", "Water", "Orange Juice", "Apple Juice", "Milk (Whole)", "Milk (Skim)",
                    "Almond Milk (Unsweetened)", "Sprite"]
        for name in none {
            XCTAssertEqual(try template(name).caffeineMgPer100ml, 0, name)
        }
        XCTAssertNil(try template("Protein Shake").caffeineMgPer100ml)
    }

    func testParseCaffeineBlankZeroAndInvalid() {
        for (text, mg) in [("", nil), ("  ", nil), ("0", 0), ("12,5", 12.5), (" 63 ", 63)] as [(String, Double?)] {
            let parsed = Drink.parseCaffeine(text)
            XCTAssertTrue(parsed.valid, text)
            XCTAssertEqual(parsed.mg, mg, text)
        }
        for text in ["-1", "abc", "inf", "nan"] {
            XCTAssertFalse(Drink.parseCaffeine(text).valid, text)
        }
    }

    func testUnknownAndZeroCaffeineAreDistinctAndTotalled() throws {
        let context = try makeContext()
        context.insert(drink("unknown"))
        context.insert(drink("none", caffeine: 0))
        try context.save()
        let saved = try ModelContext(context.container).fetch(FetchDescriptor<Drink>())
        XCTAssertEqual(saved.count, 2)
        XCTAssertNil(try XCTUnwrap(saved.first { $0.name == "unknown" }).caffeineMg)
        XCTAssertEqual(saved.first { $0.name == "none" }?.caffeineMg, 0)

        let some = Meal(name: "a", drinks: [drink(), drink(caffeine: 0), drink(caffeine: 63)])
        let none = Meal(name: "b", drinks: [drink(), drink(caffeine: 0)])
        let more = Meal(name: "c", drinks: [drink(caffeine: 40)])
        XCTAssertEqual(some.totalCaffeineMg, 63)
        XCTAssertEqual(none.totalCaffeineMg, 0)
        XCTAssertEqual(DailySummary(date: Date(), dateString: "today", meals: [some, none, more]).totalCaffeineMg, 103)
    }
}

final class DrinkTimeTests: XCTestCase {
    func testDrinkTimeFollowsMealTime() {
        let mealTime = day(0, hour: 12)
        let exact = drink(at: mealTime)
        let close = drink(at: mealTime.addingTimeInterval(20))
        var link = DrinkTimeLink()
        link.track([exact, close], mealTime: mealTime)
        XCTAssertEqual(link.following, [exact.id, close.id])

        let newTime = day(-1, hour: 23).addingTimeInterval(59 * 60) // the previous day, across midnight
        XCTAssertEqual(link.time(of: exact, mealTime: newTime), newTime)
        link.apply(mealTime: newTime, to: [exact, close])
        XCTAssertEqual(exact.timestamp, newTime)
        XCTAssertEqual(close.timestamp, newTime)
    }

    func testChangedDrinkTimeIsKept() {
        let mealTime = day(0, hour: 12)
        let later = day(0, hour: 13)
        let custom = drink(at: later)
        var link = DrinkTimeLink()
        link.track([custom], mealTime: mealTime)
        link.apply(mealTime: day(0, hour: 9), to: [custom])
        XCTAssertEqual(custom.timestamp, later)

        // The meal time passes through the drink's own time and moves on again.
        link.track([custom], mealTime: later)
        link.apply(mealTime: day(0, hour: 15), to: [custom])
        XCTAssertEqual(custom.timestamp, later)
        XCTAssertTrue(link.following.isEmpty)
    }

    func testApplyWithUneditedMealTimeDoesNotRewrite() {
        let mealTime = day(0, hour: 12)
        let original = mealTime.addingTimeInterval(20)
        let close = drink(at: original)
        var link = DrinkTimeLink()
        link.track([close], mealTime: mealTime)
        link.apply(mealTime: mealTime, to: [close])
        XCTAssertEqual(close.timestamp, original)
    }

    func testCloneCopiesCaffeineAndUsesNewMealTime() throws {
        let context = try makeContext()
        let mealTime = day(-1, hour: 8)
        let custom = day(-1, hour: 10)
        let meal = Meal(name: "Breakfast", timestamp: mealTime)
        context.insert(meal)
        let drinks = [drink("unknown", at: mealTime), drink("none", at: mealTime, caffeine: 0),
                      drink("espresso", at: custom, caffeine: 63)]
        let food = FoodItem(name: "Egg", weight: 50, nutrition: .zero, timestamp: mealTime)
        for d in drinks { context.insert(d); d.meal = meal }
        context.insert(food)
        food.meal = meal
        meal.drinks = drinks
        meal.foods = [food]
        try context.save()

        let now = day(0, hour: 9)
        DataManager(modelContext: context).cloneMeal(meal, at: now)

        let meals = try context.fetch(FetchDescriptor<Meal>())
        XCTAssertEqual(meals.count, 2)
        let clone = try XCTUnwrap(meals.first { $0.id != meal.id })
        XCTAssertEqual(clone.timestamp, now)
        XCTAssertEqual(clone.foods?.map(\.timestamp), [now])
        let copies = try XCTUnwrap(clone.drinks)
        XCTAssertEqual(copies.map(\.timestamp), [now, now, now])
        XCTAssertNil(try XCTUnwrap(copies.first { $0.name == "unknown" }).caffeineMg)
        XCTAssertEqual(copies.first { $0.name == "none" }?.caffeineMg, 0)
        XCTAssertEqual(copies.first { $0.name == "espresso" }?.caffeineMg, 63)

        XCTAssertEqual(meal.timestamp, mealTime)
        XCTAssertEqual(food.timestamp, mealTime)
        XCTAssertEqual(drinks.map(\.timestamp), [mealTime, mealTime, custom])
        XCTAssertEqual(drinks.map(\.caffeineMg), [nil, 0, 63])
    }
}

/// The meals schema as it was before `Drink.caffeineMg`. The nested classes keep the
/// entity names, so a store written with these is what an existing install has on disk.
private enum PreCaffeineSchema {
    @Model
    final class FoodItem {
        var id: UUID = UUID()
        var name: String = ""
        var weight: Double = 0
        var carbohydrates: Double = 0
        var protein: Double = 0
        var calories: Double = 0
        var timestamp: Date = Date()
        var meal: Meal?
        init() {}
    }

    @Model
    final class Drink {
        var id: UUID = UUID()
        var name: String = ""
        var volume: Double = 0
        var carbohydrates: Double = 0
        var protein: Double = 0
        var calories: Double = 0
        var isAlcoholic: Bool = false
        var timestamp: Date = Date()
        var meal: Meal?
        init() {}
    }

    @Model
    final class Meal {
        var id: UUID = UUID()
        var name: String = ""
        @Relationship(deleteRule: .cascade, inverse: \PreCaffeineSchema.FoodItem.meal)
        var foods: [PreCaffeineSchema.FoodItem]? = []
        @Relationship(deleteRule: .cascade, inverse: \PreCaffeineSchema.Drink.meal)
        var drinks: [PreCaffeineSchema.Drink]? = []
        var timestamp: Date = Date()
        var photoData: Data?
        init() {}
    }
}

final class CaffeineMigrationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private var mealsURL: URL { directory.appendingPathComponent("meals.store") }
    private let drinkTime = Date(timeIntervalSinceReferenceDate: 800_000_000.5)

    /// In its own function so the container is released before the store is reopened.
    private func writeOldStore() throws {
        try autoreleasepool {
            let schema = Schema([PreCaffeineSchema.Meal.self, PreCaffeineSchema.FoodItem.self,
                                 PreCaffeineSchema.Drink.self])
            let config = ModelConfiguration(schema: schema, url: mealsURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            let meal = PreCaffeineSchema.Meal()
            meal.name = "Lunch"
            let food = PreCaffeineSchema.FoodItem()
            food.name = "Rice"
            let old = PreCaffeineSchema.Drink()
            old.name = "Cola"
            old.volume = 330
            old.timestamp = drinkTime
            context.insert(meal)
            context.insert(food)
            context.insert(old)
            food.meal = meal
            old.meal = meal
            try context.save()
        }
    }

    private func open() throws -> ModelContext {
        ModelContext(try WellbeingContainerFactory.make(
            mealsURL: mealsURL, wellbeingURL: directory.appendingPathComponent("wellbeing.store"),
            mealsCloudKit: .none))
    }

    private func drinkColumns() throws -> [String] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(mealsURL.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        sqlite3_busy_timeout(db, 5000) // Core Data may still be closing the store.
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA table_info(ZDRINK)", -1, &statement, nil), SQLITE_OK)
        var names: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            names.append(String(cString: sqlite3_column_text(statement, 1)))
        }
        return names
    }

    func testStoreFromBeforeCaffeineStillOpens() throws {
        try writeOldStore()
        XCTAssertTrue(try drinkColumns().contains("ZVOLUME"))
        XCTAssertFalse(try drinkColumns().contains("ZCAFFEINEMG"))

        try autoreleasepool {
            let context = try open()
            let meal = try XCTUnwrap(context.fetch(FetchDescriptor<Meal>()).first)
            XCTAssertEqual(meal.name, "Lunch")
            XCTAssertEqual(meal.foods?.map(\.name), ["Rice"])
            let old = try XCTUnwrap(meal.drinks?.first)
            XCTAssertEqual(old.name, "Cola")
            XCTAssertEqual(old.volume, 330)
            XCTAssertEqual(old.timestamp, drinkTime)
            XCTAssertNil(old.caffeineMg)
            old.caffeineMg = 0
            try context.save()
        }

        XCTAssertTrue(try drinkColumns().contains("ZCAFFEINEMG"))
        XCTAssertEqual(try open().fetch(FetchDescriptor<Drink>()).map(\.caffeineMg), [0])
    }
}
