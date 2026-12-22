import Foundation

/// What is known about one day and the night that followed it. nil = missing, never zero.
struct DayRecord: Codable, Equatable, Sendable {
    /// Start of the day.
    var day: Date

    var hasIntake = false
    /// Any meal, a photo with nothing filled in included.
    var hasMeal = false
    var unknownCaffeine = false
    var lateCaffeine: Bool?
    var caffeineTotal: Double?
    /// Times are wall-clock minutes after the day's midnight; past midnight is 1440 or more.
    var lastCaffeineMinute: Int?
    var lastCaffeineName: String?
    var alcoholCount: Int?
    var lastAlcoholMinute: Int?
    var lastAlcoholName: String?
    var lastMealMinute: Int?
    var lastMealCalories: Double?
    var activeMinutes: Double?
    /// An activity suggestion for the day is still waiting for review.
    var activityPending = false
    var sunlight: Double?
    var stress: Double?

    // Outcomes: the night after the day, and the next day's stress.
    var bedtimeMinute: Int?
    var sleepMinutes: Double?
    var sleepQuality: Double?
    var nextStress: Double?
}

/// Turns events into days.
///
/// A night belongs to the day 12 hours before it started, so going to bed after midnight,
/// or sleeping through the day after a night shift, still follows the day before. Food,
/// drink and activity in the (at most) 24 hours between the previous night and this one
/// belong to that day; anything else belongs to the date it was 5 hours earlier.
enum InsightDays {
    static let minimumMainSleep = 180
    private static let lateCaffeineMinute = 15 * 60

    static func factorDay(ofSleepStart start: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: start.addingTimeInterval(-12 * 3600))
    }

    static func day(_ day: Date, adding days: Int, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: day)!)
    }

    static func build(_ input: InsightInput, calendar: Calendar) -> [DayRecord] {
        // The longest sleep of each day, naps left out.
        var nights: [Date: SleepSpan] = [:]
        for sleep in input.sleeps where sleep.asleepMinutes >= minimumMainSleep {
            let day = factorDay(ofSleepStart: sleep.start, calendar: calendar)
            if let other = nights[day], other.asleepMinutes >= sleep.asleepMinutes { continue }
            nights[day] = sleep
        }

        var windows: [(from: Date, to: Date, day: Date)] = []
        var previousEnd = Date.distantPast
        for (day, sleep) in nights.sorted(by: { $0.value.start < $1.value.start }) {
            var from = max(previousEnd, sleep.start.addingTimeInterval(-24 * 3600))
            // Without the night before, do not reach back into the previous day.
            if nights[InsightDays.day(day, adding: -1, calendar: calendar)] == nil {
                from = max(from, calendar.date(bySettingHour: 5, minute: 0, second: 0, of: day)!)
            }
            if from < sleep.start { windows.append((from, sleep.start, day)) }
            previousEnd = max(previousEnd, sleep.end)
        }

        func assign(_ time: Date) -> Date {
            // The windows are sorted and do not overlap: find the first ending after `time`.
            var low = 0, high = windows.count
            while low < high {
                let middle = (low + high) / 2
                if windows[middle].to <= time { low = middle + 1 } else { high = middle }
            }
            if low < windows.count, windows[low].from <= time { return windows[low].day }
            return calendar.startOfDay(for: time.addingTimeInterval(-5 * 3600))
        }

        func minute(_ time: Date, after day: Date) -> Int {
            let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: time)).day!
            let clock = calendar.dateComponents([.hour, .minute], from: time)
            return days * 1440 + clock.hour! * 60 + clock.minute!
        }

        var records: [Date: DayRecord] = [:]
        func update(_ day: Date, _ change: (inout DayRecord) -> Void) {
            change(&records[day, default: DayRecord(day: day)])
        }

        var drinks: [Date: [DrinkEvent]] = [:]
        var lastMeals: [Date: MealEvent] = [:]
        for meal in input.meals {
            let day = assign(meal.time)
            if meal.hasFood { update(day) { $0.hasIntake = true } }
            // A drink on its own is not a meal; a photo with nothing filled in is.
            if meal.hasFood || meal.drinks.isEmpty {
                update(day) { $0.hasMeal = true }
                if lastMeals[day].map({ $0.time < meal.time }) ?? true { lastMeals[day] = meal }
            }
            for drink in meal.drinks {
                drinks[assign(drink.time), default: []].append(drink)
            }
        }
        for day in drinks.keys { update(day) { $0.hasIntake = true } }

        for (day, meal) in lastMeals {
            update(day) {
                $0.lastMealMinute = minute(meal.time, after: day)
                $0.lastMealCalories = meal.foodCalories
            }
        }

        for (day, record) in records where record.hasIntake {
            let had = (drinks[day] ?? []).sorted { ($0.time, $0.name) < ($1.time, $1.name) }
            update(day) { record in
                let alcohol = had.filter(\.isAlcoholic)
                record.alcoholCount = alcohol.count
                if let last = alcohol.last {
                    record.lastAlcoholMinute = minute(last.time, after: day)
                    record.lastAlcoholName = last.name
                }
                // One drink of unknown caffeine leaves the whole day out.
                if had.contains(where: { $0.caffeineMg == nil }) {
                    record.unknownCaffeine = true
                    return
                }
                let caffeine = had.filter { ($0.caffeineMg ?? 0) > 0 }
                record.caffeineTotal = caffeine.reduce(0) { $0 + ($1.caffeineMg ?? 0) }
                if let last = caffeine.last {
                    record.lastCaffeineMinute = minute(last.time, after: day)
                    record.lastCaffeineName = last.name
                }
                record.lateCaffeine = (record.lastCaffeineMinute ?? 0) >= lateCaffeineMinute
            }
        }

        for activity in input.activities {
            update(assign(activity.start)) { $0.activeMinutes = ($0.activeMinutes ?? 0) + Double(activity.minutes) }
        }
        for entry in input.sunlight {
            update(calendar.startOfDay(for: entry.day)) { $0.sunlight = ($0.sunlight ?? 0) + Double(entry.minutes) }
        }
        var stress: [Date: Double] = [:]
        for entry in input.stress {
            stress[calendar.startOfDay(for: entry.day)] = entry.level
        }
        for (day, level) in stress { update(day) { $0.stress = level } }

        for (day, sleep) in nights {
            update(day) {
                $0.bedtimeMinute = minute(sleep.start, after: day)
                $0.sleepMinutes = Double(sleep.asleepMinutes)
                $0.sleepQuality = sleep.quality.map(Double.init)
            }
        }

        for day in records.keys {
            let next = InsightDays.day(day, adding: 1, calendar: calendar)
            records[day]?.nextStress = stress[next]
        }

        // A suggestion alone does not make a day.
        for start in input.pendingActivities {
            records[assign(start)]?.activityPending = true
        }

        return records.values.sorted { $0.day < $1.day }
    }
}
