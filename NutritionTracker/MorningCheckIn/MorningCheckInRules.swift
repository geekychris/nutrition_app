import Foundation
import SwiftData

// All morning check-in rules, free of views.
//
// A day here runs from 05:00 to 05:00, so a late night counts for the evening before.

/// What may be missing from yesterday. The declaration order breaks ties.
enum MorningChip: String, CaseIterable, Identifiable {
    case lateCaffeine, alcohol, lateMeal, exercise, stressfulDay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lateCaffeine: return "Late caffeine"
        case .alcohol: return "Alcohol"
        case .lateMeal: return "Late meal"
        case .exercise: return "Exercise"
        case .stressfulDay: return "Stressful day"
        }
    }

    var symbol: String {
        switch self {
        case .lateCaffeine: return "cup.and.saucer"
        case .alcohol: return "wineglass"
        case .lateMeal: return "fork.knife"
        case .exercise: return "figure.walk"
        case .stressfulDay: return "bolt"
        }
    }
}

/// A usual drink. Nutrition and caffeine follow the volume.
struct MorningDrink: Equatable {
    var name: String
    var baseVolumeMl: Double
    var baseNutrition: NutritionInfo
    var baseCaffeineMg: Double?
    var isAlcoholic: Bool
    var volumeMl: Double
    var time: Date

    private var factor: Double { baseVolumeMl > 0 ? volumeMl / baseVolumeMl : 1 }

    var nutrition: NutritionInfo {
        NutritionInfo(carbohydrates: baseNutrition.carbohydrates * factor,
                      protein: baseNutrition.protein * factor,
                      calories: baseNutrition.calories * factor)
    }

    /// Unknown stays unknown.
    var caffeineMg: Double? { baseCaffeineMg.map { $0 * factor } }
}

struct MorningMeal: Equatable {
    struct Food: Equatable {
        var name: String
        var weight: Double
        var nutrition: NutritionInfo
    }

    var name: String
    var foods: [Food]
    var time: Date
}

/// What a tapped chip would store. Values only: nothing exists until "Done".
enum MorningDraft: Equatable {
    case drink(MorningDrink)
    case meal(MorningMeal)
    case activity(kind: ActivityKind, minutes: Int, time: Date)
    case stress(level: Int)
}

struct MorningCandidate: Equatable {
    var chip: MorningChip
    /// Days it was logged on, of the history window.
    var days: Int
    var draft: MorningDraft
}

/// The night the card asks about.
enum MorningNight {
    /// Stored, either suggested or confirmed without a rating.
    case stored(SleepEntry)
    /// The usual night, not stored.
    case offer(SleepEntry)

    var entry: SleepEntry {
        switch self {
        case .stored(let entry), .offer(let entry): return entry
        }
    }
}

enum MorningCheckInRules {
    static let dayStartHour = 5
    static let historyDays = 28
    static let minimumDays = 4
    static let chipLimit = 5
    static let lateMealMinute = 21 * 60
    static let stressfulLevel = 4
    private static let recentCount = 10

    // MARK: - Days and times

    /// The day `time` belongs to.
    static func day(of time: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: time)
        return calendar.component(.hour, from: time) < dayStartHour
            ? InsightDays.day(start, adding: -1, calendar: calendar)
            : start
    }

    private static func clockMinute(_ time: Date, calendar: Calendar) -> Int {
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        return clock.hour! * 60 + clock.minute!
    }

    /// Minutes after the midnight of the day `time` belongs to; past midnight is 1440 or more.
    private static func dayMinute(_ time: Date, calendar: Calendar) -> Int {
        let minute = clockMinute(time, calendar: calendar)
        return minute < dayStartHour * 60 ? minute + 1440 : minute
    }

    /// A clock time within `yesterday`, never later than `now`.
    static func date(minute: Int, yesterday: Date, now: Date, calendar: Calendar) -> Date {
        let day = minute < dayStartHour * 60
            ? InsightDays.day(yesterday, adding: 1, calendar: calendar)
            : calendar.startOfDay(for: yesterday)
        let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)!
        return min(date, now)
    }

    static func date(clockOf time: Date, yesterday: Date, now: Date, calendar: Calendar) -> Date {
        date(minute: clockMinute(time, calendar: calendar), yesterday: yesterday, now: now,
             calendar: calendar)
    }

    static func yesterday(_ now: Date, calendar: Calendar) -> Date {
        InsightDays.day(calendar.startOfDay(for: now), adding: -1, calendar: calendar)
    }

    /// The first day of history.
    static func historyStart(_ now: Date, calendar: Calendar) -> Date {
        InsightDays.day(yesterday(now, calendar: calendar), adding: -historyDays, calendar: calendar)
    }

    // MARK: - Chips

    /// The chips usually logged but not logged yesterday, the most usual first.
    static func candidates(drinks: [Drink], meals: [Meal], activities: [ActivityEntry],
                           stress: [StressEntry], disabled: Set<WellbeingKind>,
                           now: Date, calendar: Calendar) -> [MorningCandidate] {
        let yesterday = yesterday(now, calendar: calendar)
        let first = historyStart(now, calendar: calendar)
        func isHistory(_ day: Date) -> Bool { day >= first && day < yesterday }
        func isYesterday(_ time: Date) -> Bool { day(of: time, calendar: calendar) == yesterday }
        func inHistory(_ time: Date) -> Bool { isHistory(day(of: time, calendar: calendar)) }
        func days(_ times: [Date]) -> Int { Set(times.map { day(of: $0, calendar: calendar) }).count }
        func usualTime(_ times: [Date]) -> Date {
            let recent = times.sorted(by: >).prefix(recentCount)
            let minute = SleepRules.circularMedian(recent.map { clockMinute($0, calendar: calendar) })
            return date(minute: minute, yesterday: yesterday, now: now, calendar: calendar)
        }

        var result: [MorningCandidate] = []
        func add(_ chip: MorningChip, days: Int, _ draft: () -> MorningDraft?) {
            guard days >= minimumDays, let draft = draft() else { return }
            result.append(MorningCandidate(chip: chip, days: days, draft: draft))
        }

        func isLateCaffeine(_ drink: Drink) -> Bool {
            (drink.caffeineMg ?? 0) > 0
                && dayMinute(drink.timestamp, calendar: calendar) >= InsightDays.lateCaffeineMinute
        }

        func addDrink(_ chip: MorningChip, matching: (Drink) -> Bool, logged: (Drink) -> Bool) {
            guard !drinks.contains(where: { isYesterday($0.timestamp) && logged($0) }) else { return }
            let own = drinks.filter { inHistory($0.timestamp) && matching($0) }
            add(chip, days: days(own.map(\.timestamp))) {
                let usual = mostUsual(own, name: \.name, time: \.timestamp, calendar: calendar)
                guard let latest = usual.first else { return nil }
                return .drink(MorningDrink(
                    name: latest.name, baseVolumeMl: latest.volume, baseNutrition: latest.nutrition,
                    baseCaffeineMg: latest.caffeineMg, isAlcoholic: latest.isAlcoholic,
                    volumeMl: latest.volume, time: usualTime(usual.map(\.timestamp))))
            }
        }

        addDrink(.lateCaffeine, matching: { !$0.isAlcoholic && isLateCaffeine($0) }, logged: isLateCaffeine)
        addDrink(.alcohol, matching: \.isAlcoholic, logged: \.isAlcoholic)

        func isLate(_ meal: Meal) -> Bool {
            dayMinute(meal.timestamp, calendar: calendar) >= lateMealMinute
        }
        // A photo with nothing filled in is a meal too; a drink on its own is not.
        if !meals.contains(where: {
            isYesterday($0.timestamp) && isLate($0)
                && (!($0.foods ?? []).isEmpty || ($0.drinks ?? []).isEmpty)
        }) {
            let own = meals.filter { inHistory($0.timestamp) && isLate($0) && !($0.foods ?? []).isEmpty }
            add(.lateMeal, days: days(own.map(\.timestamp))) {
                let usual = mostUsual(own, name: \.name, time: \.timestamp, calendar: calendar)
                guard let latest = usual.first else { return nil }
                let foods = (latest.foods ?? []).map {
                    MorningMeal.Food(name: $0.name, weight: $0.weight, nutrition: $0.nutrition)
                }
                return .meal(MorningMeal(name: latest.name, foods: foods,
                                         time: usualTime(usual.map(\.timestamp))))
            }
        }

        // Any status: a suggestion or a dismissal means it is already known about.
        if !disabled.contains(.activity), !activities.contains(where: { isYesterday($0.start) }) {
            let own = activities.filter { $0.status == .confirmed && inHistory($0.start) }
            add(.exercise, days: days(own.map(\.start))) {
                guard let usual = ActivityRules.usual(from: own, now: now, calendar: calendar).first
                else { return nil }
                let start = ActivityRules.startTime(for: usual.kind, minutes: usual.minutes,
                                                    day: yesterday, history: activities,
                                                    now: now, calendar: calendar)
                return .activity(kind: usual.kind, minutes: usual.minutes,
                                 time: date(clockOf: start, yesterday: yesterday, now: now,
                                            calendar: calendar))
            }
        }

        let stressByDay = Dictionary(grouping: stress) { StressRules.dayOf($0, calendar: calendar) }
        if !disabled.contains(.stress), stressByDay[yesterday] == nil {
            let levels = stressByDay
                .filter { isHistory($0.key) }
                .sorted { $0.key > $1.key }
                .compactMap { StressRules.value(of: $0.value) }
                .filter { $0.status == .confirmed && $0.level >= stressfulLevel }
                .map(\.level)
            add(.stressfulDay, days: levels.count) {
                let recent = levels.prefix(recentCount).sorted()
                let middle = recent.count / 2
                let median = recent.count.isMultiple(of: 2)
                    ? (recent[middle - 1] + recent[middle] + 1) / 2
                    : recent[middle]
                return .stress(level: median)
            }
        }

        let order = MorningChip.allCases
        return Array(result
            .sorted { ($1.days, order.firstIndex(of: $0.chip)!) < ($0.days, order.firstIndex(of: $1.chip)!) }
            .prefix(chipLimit))
    }

    /// The records under the name seen on the most days (the more recent on a tie), newest first.
    private static func mostUsual<T>(_ records: [T], name: (T) -> String, time: (T) -> Date,
                                     calendar: Calendar) -> [T] {
        let groups = Dictionary(grouping: records) {
            name($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func rank(_ group: [T]) -> (Int, Date) {
            (Set(group.map { day(of: time($0), calendar: calendar) }).count, group.map(time).max()!)
        }
        let best = groups.values.max { rank($0) < rank($1) } ?? []
        return best.sorted { time($0) > time($1) }
    }

    // MARK: - Last night

    /// Nil when there is nothing to ask: sleep is off, or the night is already rated.
    static func lastNight(store: WellbeingStore, disabled: Set<WellbeingKind>,
                          now: Date) throws -> MorningNight? {
        guard !disabled.contains(.sleep) else { return nil }
        let today = store.calendar.startOfDay(for: now)
        let nights = try store.sleep(on: today).filter(SleepRules.isNight)
        func longest(_ status: EntryStatus) -> SleepEntry? {
            nights.filter { $0.status == status }.max { $0.asleepMinutes < $1.asleepMinutes }
        }
        // A confirmed night wins: a pending replacement is asked about in Suggestions.
        if let confirmed = longest(.confirmed) {
            return confirmed.quality == nil ? .stored(confirmed) : nil
        }
        if let suggested = longest(.suggested) { return .stored(suggested) }
        return try (SleepRules.offer(today, store: store, now: now) as? SleepEntry).map(MorningNight.offer)
    }

    // MARK: - When

    /// The end of today's recorded night, or the usual wake time.
    static func wakeTime(store: WellbeingStore, now: Date) throws -> Date {
        let calendar = store.calendar
        let today = calendar.startOfDay(for: now)
        let recorded = try store.sleep(on: today)
            .filter { $0.status != .dismissed && SleepRules.isNight($0) }
            .max { $0.asleepMinutes < $1.asleepMinutes }
        if let recorded { return recorded.end }
        let all = try store.context.fetch(FetchDescriptor<SleepEntry>())
        let times = SleepRules.usualTimes(from: all, calendar: calendar)
        return SleepRules.interval(for: times, wakeDay: today, calendar: calendar).end
    }

    static func isTimeToShow(wake: Date, now: Date, calendar: Calendar) -> Bool {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now)!
        return wake <= now && now < noon
    }
}
