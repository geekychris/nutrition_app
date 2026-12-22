import Foundation
import SwiftUI
import SwiftData

class DataManager: ObservableObject {
    var modelContext: ModelContext
    
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }
    
    func addMeal(_ meal: Meal) {
        modelContext.insert(meal)
        try? modelContext.save()
    }
    
    func deleteMeal(_ meal: Meal) {
        modelContext.delete(meal)
        try? modelContext.save()
    }
    
    func updateMeal(_ meal: Meal) {
        // SwiftData automatically tracks changes
        try? modelContext.save()
    }
    
    /// Copies a meal and its items, all timed `now`.
    func cloneMeal(_ meal: Meal, at now: Date = Date()) {
        // Create copies of all foods
        let clonedFoods = (meal.foods ?? []).map { originalFood in
            FoodItem(
                name: originalFood.name,
                weight: originalFood.weight,
                nutrition: originalFood.nutrition,
                timestamp: now
            )
        }
        
        // Create copies of all drinks
        let clonedDrinks = (meal.drinks ?? []).map { originalDrink in
            Drink(
                name: originalDrink.name,
                volume: originalDrink.volume,
                nutrition: originalDrink.nutrition,
                isAlcoholic: originalDrink.isAlcoholic,
                timestamp: now,
                caffeineMg: originalDrink.caffeineMg
            )
        }
        
        let clonedMeal = Meal(
            name: meal.name,
            foods: [],
            drinks: [],
            timestamp: now,
            photoData: meal.photoData
        )
        
        // Insert meal first
        modelContext.insert(clonedMeal)
        
        // Then insert and link foods and drinks
        for food in clonedFoods {
            modelContext.insert(food)
            food.meal = clonedMeal
        }
        for drink in clonedDrinks {
            modelContext.insert(drink)
            drink.meal = clonedMeal
        }
        
        clonedMeal.foods = clonedFoods
        clonedMeal.drinks = clonedDrinks
        
        try? modelContext.save()
    }
    
    func getDailySummaries(meals: [Meal]) -> [DailySummary] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: meals) { meal in
            calendar.startOfDay(for: meal.timestamp)
        }
        
        return grouped.map { date, meals in
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            return DailySummary(
                date: date,
                dateString: formatter.string(from: date),
                meals: meals.sorted { $0.timestamp < $1.timestamp }
            )
        }.sorted { $0.date > $1.date }
    }
    
    func getWeeklySummaries(meals: [Meal], weeks: Int = 4) -> [(weekStart: Date, nutrition: NutritionInfo)] {
        let calendar = Calendar.current
        let now = Date()
        
        var summaries: [(Date, NutritionInfo)] = []
        
        for weekOffset in 0..<weeks {
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: -weekOffset, to: now),
                  let weekStartDay = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: weekStart)),
                  let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStartDay) else {
                continue
            }
            
            let weekMeals = meals.filter { meal in
                meal.timestamp >= weekStartDay && meal.timestamp < weekEnd
            }
            
            let totalNutrition = weekMeals.reduce(NutritionInfo.zero) { $0 + $1.totalNutrition }
            summaries.append((weekStartDay, totalNutrition))
        }
        
        return summaries.sorted { $0.0 < $1.0 }
    }
}
