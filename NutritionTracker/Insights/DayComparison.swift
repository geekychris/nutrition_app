import Foundation

/// What was different about one day, compared with the median of the 28 days before it.
enum DayComparison {
    static let historyDays = 28
    static let minimumHistory = 7
    static let maximumDifferences = 3

    static func compare(day: Date, days: [DayRecord], calendar: Calendar) -> DayComparisonResult {
        let target = calendar.startOfDay(for: day)
        let start = InsightDays.day(target, adding: -historyDays, calendar: calendar)
        let history = days.filter { $0.day >= start && $0.day < target }
        let record = days.first { $0.day == target } ?? DayRecord(day: target)

        var found: [(difference: Difference, strength: Double)] = []
        var hasHistory = false
        var compared = false

        func check(_ factor: InsightFactor, threshold: Double, share: Double = 0,
                   drink: (name: String?, minute: Int?) = (nil, nil),
                   _ read: (DayRecord) -> Double?) {
            let earlier = history.compactMap(read)
            guard earlier.count >= minimumHistory, let typical = InsightEngine.median(earlier) else { return }
            hasHistory = true
            guard let value = read(record) else { return }
            compared = true
            let size = abs(value - typical)
            guard size >= threshold, size >= share * typical else { return }
            found.append((Difference(factor: factor, value: value, typical: typical,
                                     drinkName: drink.name, drinkMinute: drink.minute), size / threshold))
        }

        check(.lateCaffeine, threshold: 90,
              drink: (record.lastCaffeineName, record.lastCaffeineMinute)) { $0.lastCaffeineMinute.map(Double.init) }
        check(.caffeineTotal, threshold: 80) { $0.caffeineTotal }
        check(.alcohol, threshold: 1,
              drink: (record.lastAlcoholName, record.lastAlcoholMinute)) { $0.alcoholCount.map(Double.init) }
        check(.lastMealTime, threshold: 90) { $0.lastMealMinute.map(Double.init) }
        check(.lastMealSize, threshold: 200, share: 0.35) { $0.lastMealCalories }
        check(.activeMinutes, threshold: 20) { $0.activeMinutes }
        check(.sunlight, threshold: 30) { $0.sunlight }
        check(.stress, threshold: 1) { $0.stress }

        if !found.isEmpty {
            let ranked = found.enumerated()
                .sorted { ($1.element.strength, $0.offset) < ($0.element.strength, $1.offset) }
                .prefix(maximumDifferences)
            return .differences(ranked.map(\.element.difference))
        }
        if !hasHistory { return .notEnoughHistory }
        return compared ? .nothingStoodOut : .nothingLogged
    }
}
