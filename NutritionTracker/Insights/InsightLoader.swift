import Foundation
import SwiftData

/// Reads what the insights need. It only fetches, on a context of its own, so it can run
/// off the main thread.
enum InsightLoader {
    /// `disabled` kinds are turned off in Settings: their entries are left out entirely.
    static func load(container: ModelContainer, disabled: Set<WellbeingKind>,
                     calendar: Calendar) throws -> InsightInput {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var input = InsightInput()

        var meals = FetchDescriptor<Meal>()
        meals.relationshipKeyPathsForPrefetching = [\.foods, \.drinks]
        input.meals = try context.fetch(meals).map { meal in
            let foods = meal.foods ?? []
            return MealEvent(
                time: meal.timestamp,
                foodCalories: foods.isEmpty ? nil : foods.reduce(0) { $0 + $1.calories },
                drinks: (meal.drinks ?? []).map {
                    DrinkEvent(name: $0.name, time: $0.timestamp, caffeineMg: $0.caffeineMg,
                               isAlcoholic: $0.isAlcoholic)
                })
        }

        /// Only what the user has confirmed counts.
        func confirmed<E: WellbeingEntry>(_ type: E.Type, _ kind: WellbeingKind) throws -> [E] {
            guard !disabled.contains(kind) else { return [] }
            return try context.fetch(FetchDescriptor<E>()).filter { $0.status == .confirmed }
        }

        input.sleeps = try confirmed(SleepEntry.self, .sleep).map {
            SleepSpan(start: $0.start, end: $0.end, asleepMinutes: $0.asleepMinutes, quality: $0.quality)
        }
        input.activities = try confirmed(ActivityEntry.self, .activity).map {
            ActivitySpan(start: $0.start, minutes: $0.durationMinutes)
        }
        if !disabled.contains(.activity) {
            input.pendingActivities = try context.fetch(FetchDescriptor<ActivityEntry>())
                .filter { $0.status == .suggested }.map(\.start)
        }
        let sunlight = Dictionary(grouping: try confirmed(SunlightEntry.self, .sunlight)) {
            calendar.startOfDay(for: $0.day)
        }
        input.sunlight = sunlight.map { day, entries in
            DaySunlight(day: day, minutes: entries.reduce(0) { $0 + $1.minutes })
        }.sorted { $0.day < $1.day }
        let stress = Dictionary(grouping: try confirmed(StressEntry.self, .stress)) {
            calendar.startOfDay(for: $0.day)
        }
        input.stress = stress.map { day, entries in
            DayStress(day: day, level: Double(entries.reduce(0) { $0 + $1.level }) / Double(entries.count))
        }.sorted { $0.day < $1.day }

        return input
    }
}
