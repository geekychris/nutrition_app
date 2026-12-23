#if DEBUG
import Foundation
import SwiftData

/// Writes generated records into a Lab context. Never call it with the user's own store.
enum ScenarioLoader {
    static let sourceName = "Scenario Lab"

    /// `calendar` supplies the time zone days are shown in: sunlight and stress keep their
    /// date there, whatever zone the made-up person was in.
    static func load(_ data: GeneratedData, into context: ModelContext, calendar: Calendar) throws {
        let gregorian = LocalDay.calendar(calendar.timeZone)
        func midnight(_ day: LocalDay) -> Date {
            day.date(minutes: 12 * 60, in: calendar.timeZone)  // the models take the start of the day
        }

        for record in data.meals {
            let meal = Meal(name: record.name, timestamp: record.time)
            context.insert(meal)
            let foods = record.foods.map { food in
                FoodItem(name: food.name, weight: food.weight,
                         nutrition: NutritionInfo(carbohydrates: food.carbohydrates, protein: food.protein,
                                                  calories: food.calories),
                         timestamp: record.time)
            }
            let drinks = record.drinks.map { drink in
                Drink(name: drink.name, volume: drink.volume,
                      nutrition: NutritionInfo(carbohydrates: drink.carbohydrates, protein: drink.protein,
                                               calories: drink.calories),
                      isAlcoholic: drink.isAlcoholic, timestamp: drink.time, caffeineMg: drink.caffeineMg)
            }
            for food in foods {
                context.insert(food)
                food.meal = meal
            }
            for drink in drinks {
                context.insert(drink)
                drink.meal = meal
            }
            meal.foods = foods
            meal.drinks = drinks
        }
        for record in data.sleeps {
            context.insert(SleepEntry(start: record.start, end: record.end, asleepMinutes: record.asleepMinutes,
                                      quality: record.quality, sourceName: sourceName))
        }
        for record in data.activities {
            context.insert(ActivityEntry(kind: ActivityKind(rawValue: record.kind) ?? .other, start: record.start,
                                         durationMinutes: record.durationMinutes, intensity: record.intensity,
                                         sourceName: sourceName))
        }
        for record in data.sunlight {
            context.insert(SunlightEntry(day: midnight(record.day), minutes: record.minutes,
                                         sourceName: sourceName, calendar: gregorian))
        }
        for record in data.stress {
            context.insert(StressEntry(day: midnight(record.day), level: record.level,
                                       sourceName: sourceName, calendar: gregorian))
        }
        for record in data.measurements {
            context.insert(BodyMeasurement(
                kind: BodyMeasurementKind(rawValue: record.kind) ?? .weight, timestamp: record.timestamp,
                weightKg: record.weightKg, systolic: record.systolic, diastolic: record.diastolic,
                sourceName: sourceName))
        }
        try context.save()
    }

    /// Stores today's suggestion as the Health import would, if the signals give one.
    static func loadSuggestion(_ signals: StressSignals, today: LocalDay, into context: ModelContext,
                               calendar: Calendar) throws -> StressSuggestion? {
        let gregorian = LocalDay.calendar(calendar.timeZone)
        let day = today.date(minutes: 12 * 60, in: calendar.timeZone)
        guard let suggestion = StressSuggestionRules.suggestion(for: day, signals: signals,
                                                                calendar: gregorian) else { return nil }
        context.insert(StressEntry(day: day, level: suggestion.level, evidence: suggestion.evidence,
                                   source: .appleHealth, sourceName: sourceName,
                                   status: .suggested, calendar: gregorian))
        try context.save()
        return suggestion
    }
}
#endif
