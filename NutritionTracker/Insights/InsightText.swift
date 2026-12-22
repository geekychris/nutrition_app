import Foundation

/// The words for the structured findings. "Tends to go with", never a cause or advice.
struct InsightText {
    var locale: Locale = .current
    var calendar: Calendar = .current

    static let footer = "These are things that tend to go together in your own data. "
        + "They do not show that one causes another, and this is not medical advice."

    // MARK: - Findings

    func title(_ finding: Finding) -> String {
        let factor: String
        switch finding.factor {
        case .lateCaffeine: factor = "Late caffeine"
        case .caffeineTotal: factor = "More caffeine"
        case .alcohol: factor = "Alcohol"
        case .lastMealTime: factor = "A later last meal"
        case .lastMealSize: factor = "A bigger last meal"
        case .activeMinutes: factor = "More activity"
        case .sunlight: factor = "More sunlight"
        case .stress: factor = "Higher stress"
        case .lateBedtime: factor = "A late bedtime"
        }
        let up = finding.difference > 0
        let outcome: String
        switch finding.outcome {
        case .sleepMinutes: outcome = up ? "longer sleep" : "shorter sleep"
        case .sleepQuality: outcome = up ? "better sleep quality" : "worse sleep quality"
        case .stress: outcome = up ? "more stress the next day" : "less stress the next day"
        }
        return "\(factor) tends to go with \(outcome)"
    }

    func detail(_ finding: Finding) -> String {
        let up = finding.difference > 0
        let size = abs(finding.difference)
        let outcome: String
        switch finding.outcome {
        case .sleepMinutes:
            outcome = "you slept \(Int(size.rounded())) minutes \(up ? "more" : "less") on average"
        case .sleepQuality:
            outcome = "your sleep quality was \(decimal(size)) points \(up ? "higher" : "lower") on average (out of 5)"
        case .stress:
            outcome = "your stress the next day was \(decimal(size)) points \(up ? "higher" : "lower") "
                + "on average (out of 5)"
        }
        var text = "\(condition(finding)), \(outcome) (\(finding.withCount) days vs \(finding.withoutCount))."
        for companion in finding.companions {
            text += " " + note(companion)
        }
        return text
    }

    private func condition(_ finding: Finding) -> String {
        let split = finding.splitValue ?? 0
        let more = finding.splitInclusive ? "at least" : "more than"
        switch finding.factor {
        case .lateCaffeine:
            return "On days with caffeine after \(time(15 * 60))"
        case .caffeineTotal:
            return "On days with \(more) \(number(split)) mg of caffeine"
        case .alcohol:
            return "On days with alcohol"
        case .lastMealTime:
            let after = finding.splitInclusive ? "at or after" : "after"
            return "On days when your last meal was \(after) \(time(Int(split.rounded())))"
        case .lastMealSize:
            return "On days when your last meal was \(more) \(number(split)) kcal"
        case .activeMinutes:
            return "On days with \(more) \(number(split)) active minutes"
        case .sunlight:
            return "On days with \(more) \(number(split)) minutes of sunlight"
        case .stress:
            let above = finding.splitInclusive ? "of \(decimal(split, whole: true)) or more"
                : "above \(decimal(split, whole: true))"
            return "On days with stress \(above) (out of 5)"
        case .lateBedtime:
            return "On nights you went to bed more than an hour later than usual"
        }
    }

    private func note(_ companion: Companion) -> String {
        let what: String
        switch companion.factor {
        case .lateCaffeine: what = "late caffeine"
        case .caffeineTotal: what = "more caffeine"
        case .alcohol: what = "alcohol"
        case .lastMealTime: what = "a later last meal"
        case .lastMealSize: what = "a bigger last meal"
        case .activeMinutes: what = "more activity"
        case .sunlight: what = "more sunlight"
        case .stress: what = "higher stress"
        case .lateBedtime: what = "a late bedtime"
        }
        return "Those days also tended to be days \(companion.inverse ? "without" : "with") \(what), "
            + "so these can't be told apart."
    }

    // MARK: - One day

    func line(_ difference: Difference) -> String {
        let value = difference.value
        let typical = difference.typical
        switch difference.factor {
        case .lateCaffeine:
            let usually = value > typical ? "you usually have your last caffeine by \(time(Int(typical.rounded())))."
                : "your last caffeine is usually later, around \(time(Int(typical.rounded())))."
            return "\(difference.drinkName ?? "Caffeine") at \(time(Int(value))); \(usually)"
        case .caffeineTotal:
            return "\(number(value)) mg of caffeine; your typical day has \(number(typical)) mg."
        case .alcohol:
            let drinks = value == 1 ? "1 alcoholic drink" : "\(number(value)) alcoholic drinks"
            var had = value == 0 ? "No alcohol" : drinks
            if value > 0, let name = difference.drinkName, let minute = difference.drinkMinute {
                had += " (the last, \(name), at \(time(minute)))"
            }
            return "\(had); you usually have \(typical == 0 ? "none" : decimal(typical, whole: true))."
        case .lastMealTime:
            return "Last meal at \(time(Int(value))); yours is usually around \(time(Int(typical.rounded())))."
        case .lastMealSize:
            return "Last meal of \(number(value)) kcal; yours is usually about \(number(typical)) kcal."
        case .activeMinutes:
            return "\(number(value)) active minutes; you usually have \(number(typical))."
        case .sunlight:
            return "\(number(value)) minutes of sunlight; you usually get \(number(typical))."
        case .stress:
            return "Stress \(decimal(value, whole: true)) out of 5; "
                + "your typical day is \(decimal(typical, whole: true))."
        case .lateBedtime:
            return ""  // not part of the one-day comparison
        }
    }

    /// What to show when there is no list of differences.
    func message(_ result: DayComparisonResult) -> String? {
        switch result {
        case .differences: return nil
        case .nothingStoodOut: return "Nothing stood out from your typical day."
        case .nothingLogged: return "Nothing is logged for this day that can be compared."
        case .notEnoughHistory: return "Not enough earlier days yet to know your typical day."
        }
    }

    // MARK: - Screen

    func status(_ report: InsightReport) -> String? {
        switch report.status {
        case .needsNights(let nights):
            return nights == 1 ? "1 more night to go" : "\(nights) more nights to go"
        case .needsVariety:
            return "Not enough days both with and without any one thing yet."
        case .noPatterns:
            return "No clear patterns in the last \(report.periodDays) days."
        case .patterns:
            return nil
        }
    }

    func coverage(_ report: InsightReport) -> [String] {
        let coverage = report.coverage
        let total = report.periodDays
        var lines = [
            "Meals logged on \(coverage.meals) of \(total) days",
            "Sleep recorded on \(coverage.sleep) of \(total) days",
            "Activity recorded on \(coverage.activity) of \(total) days",
            "Sunlight recorded on \(coverage.sunlight) of \(total) days",
            "Stress recorded on \(coverage.stress) of \(total) days"
        ]
        if coverage.unknownCaffeine > 0 {
            let days = coverage.unknownCaffeine == 1 ? "1 day" : "\(coverage.unknownCaffeine) days"
            lines.append("Drinks with unknown caffeine on \(days), left out of the caffeine comparisons")
        }
        if coverage.restDays == 1 {
            lines.append("1 day with no activity recorded is compared as a day without activity")
        } else if coverage.restDays > 1 {
            lines.append("\(coverage.restDays) days with no activity recorded are compared as days without activity")
        }
        return lines
    }

    // MARK: - Numbers and times

    private func number(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    /// One decimal; with `whole`, none when there is nothing after the point.
    private func decimal(_ value: Double, whole: Bool = false) -> String {
        if whole, value == value.rounded() { return number(value) }
        return String(format: "%.1f", locale: locale, value)
    }

    /// "3 pm" or "9:10 pm" (or the locale's 24-hour form), from minutes after a midnight.
    private func time(_ minute: Int) -> String {
        let minute = ((minute % 1440) + 1440) % 1440
        let date = calendar.date(from: DateComponents(
            year: 2001, month: 1, day: 15, hour: minute / 60, minute: minute % 60))!
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        // A 24-hour clock needs the minutes: a bare "15" does not read as a time.
        let hourPattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? ""
        let is24Hour = hourPattern.contains("H") || hourPattern.contains("k")
        formatter.setLocalizedDateFormatFromTemplate(minute % 60 == 0 && !is24Hour ? "j" : "jmm")
        if locale.identifier.hasPrefix("en") {
            formatter.amSymbol = "am"
            formatter.pmSymbol = "pm"
        }
        return formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }
}
