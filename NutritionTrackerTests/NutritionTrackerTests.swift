import XCTest
import SwiftData
import SwiftUI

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
        let db = NutritionDatabase()
        XCTAssertEqual(db.searchDrinks("").count, db.drinks.count)
        let hits = db.searchDrinks("mojito")
        XCTAssertEqual(hits.map(\.name), ["Mojito"])
        XCTAssertTrue(hits[0].isAlcoholic)
        XCTAssertTrue(db.searchDrinks("zzzz-no-such-drink-zzzz").isEmpty)
    }
}
