import Foundation
import SwiftData

struct NutritionInfo: Codable, Hashable {
    var carbohydrates: Double  // in grams
    var protein: Double        // in grams
    var calories: Double       // in kcal
    
    static var zero: NutritionInfo {
        NutritionInfo(carbohydrates: 0, protein: 0, calories: 0)
    }
    
    static func + (lhs: NutritionInfo, rhs: NutritionInfo) -> NutritionInfo {
        NutritionInfo(
            carbohydrates: lhs.carbohydrates + rhs.carbohydrates,
            protein: lhs.protein + rhs.protein,
            calories: lhs.calories + rhs.calories
        )
    }
}

@Model
final class FoodItem {
    var id: UUID = UUID()
    var name: String = ""
    var weight: Double = 0  // in grams
    var carbohydrates: Double = 0
    var protein: Double = 0
    var calories: Double = 0
    var timestamp: Date = Date()
    var meal: Meal?
    
    var nutrition: NutritionInfo {
        NutritionInfo(carbohydrates: carbohydrates, protein: protein, calories: calories)
    }
    
    init(name: String, weight: Double, nutrition: NutritionInfo, timestamp: Date = Date()) {
        self.id = UUID()
        self.name = name
        self.weight = weight
        self.carbohydrates = nutrition.carbohydrates
        self.protein = nutrition.protein
        self.calories = nutrition.calories
        self.timestamp = timestamp
    }
}

@Model
final class Drink {
    var id: UUID = UUID()
    var name: String = ""
    var volume: Double = 0  // in ml
    var carbohydrates: Double = 0
    var protein: Double = 0
    var calories: Double = 0
    var isAlcoholic: Bool = false
    var timestamp: Date = Date()
    var caffeineMg: Double?  // nil = unknown, 0 = none
    var meal: Meal?
    
    var nutrition: NutritionInfo {
        NutritionInfo(carbohydrates: carbohydrates, protein: protein, calories: calories)
    }
    
    init(name: String, volume: Double, nutrition: NutritionInfo, isAlcoholic: Bool, timestamp: Date = Date(), caffeineMg: Double? = nil) {
        self.id = UUID()
        self.name = name
        self.volume = volume
        self.carbohydrates = nutrition.carbohydrates
        self.protein = nutrition.protein
        self.calories = nutrition.calories
        self.isAlcoholic = isAlcoholic
        self.timestamp = timestamp
        self.caffeineMg = caffeineMg
    }
    
    /// Parses a typed caffeine amount. Blank is valid and means unknown.
    static func parseCaffeine(_ text: String) -> (valid: Bool, mg: Double?) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return (true, nil) }
        guard let mg = Double(trimmed.replacingOccurrences(of: ",", with: ".")),
              mg.isFinite, mg >= 0 else {
            return (false, nil)
        }
        return (true, mg)
    }
}

@Model
final class Meal {
    var id: UUID = UUID()
    var name: String = ""
    @Relationship(deleteRule: .cascade, inverse: \FoodItem.meal)
    var foods: [FoodItem]? = []
    @Relationship(deleteRule: .cascade, inverse: \Drink.meal)
    var drinks: [Drink]? = []
    var timestamp: Date = Date()
    var photoData: Data?  // Store image as Data for persistence
    
    var totalNutrition: NutritionInfo {
        let foodNutrition = (foods ?? []).reduce(NutritionInfo.zero) { $0 + $1.nutrition }
        let drinkNutrition = (drinks ?? []).reduce(NutritionInfo.zero) { $0 + $1.nutrition }
        return foodNutrition + drinkNutrition
    }
    
    /// Known caffeine only; drinks with unknown caffeine add nothing.
    var totalCaffeineMg: Double {
        (drinks ?? []).compactMap(\.caffeineMg).reduce(0, +)
    }
    
    var isIncomplete: Bool {
        // Meal is incomplete if it has a photo but no foods or drinks
        return photoData != nil && (foods?.isEmpty ?? true) && (drinks?.isEmpty ?? true)
    }
    
    init(name: String, foods: [FoodItem] = [], drinks: [Drink] = [], timestamp: Date = Date(), photoData: Data? = nil) {
        self.id = UUID()
        self.name = name
        self.foods = foods
        self.drinks = drinks
        self.timestamp = timestamp
        self.photoData = photoData
    }
}

struct DailySummary: Identifiable {
    var id: String { dateString }
    var date: Date
    var dateString: String
    var meals: [Meal]
    
    var totalNutrition: NutritionInfo {
        meals.reduce(NutritionInfo.zero) { $0 + $1.totalNutrition }
    }
    
    var totalCaffeineMg: Double {
        meals.reduce(0) { $0 + $1.totalCaffeineMg }
    }
}

/// Which drinks in an editing session move with the meal's time. A drink is judged once,
/// when first seen: it follows if it was had in the same minute as the meal.
struct DrinkTimeLink {
    private var seen: Set<UUID> = []
    private(set) var following: Set<UUID> = []
    
    /// The pickers only show minutes, so times in the same minute count as equal.
    static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a, equalTo: b, toGranularity: .minute)
    }
    
    mutating func track(_ drinks: [Drink], mealTime: Date) {
        for drink in drinks where seen.insert(drink.id).inserted {
            if Self.sameMinute(drink.timestamp, mealTime) {
                following.insert(drink.id)
            }
        }
    }
    
    /// The drink's time if the meal is saved at `mealTime`.
    func time(of drink: Drink, mealTime: Date) -> Date {
        if following.contains(drink.id), !Self.sameMinute(drink.timestamp, mealTime) {
            return mealTime
        }
        return drink.timestamp
    }
    
    func apply(mealTime: Date, to drinks: [Drink]) {
        for drink in drinks {
            let newTime = time(of: drink, mealTime: mealTime)
            if newTime != drink.timestamp {
                drink.timestamp = newTime
            }
        }
    }
}
