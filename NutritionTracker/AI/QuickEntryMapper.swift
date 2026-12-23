import Foundation

// From what was typed to entries that could be saved. All times, names and defaults are
// decided here; no model object is created.

enum QuickEntryPayload: Equatable {
    /// `typedTimes`: the sentence said when; otherwise a stored night keeps its times.
    case sleep(start: Date, end: Date, quality: Int?, typedTimes: Bool)
    /// `typedStart`: otherwise `ActivityRules.log` picks the start when added.
    case activity(kind: ActivityKind, minutes: Int, start: Date, typedStart: Bool)
    case sunlight(minutes: Int)
    case drink(template: DrinkTemplate, quantity: Int, volumeMl: Double, time: Date)
}

/// An entry waiting for the user to add or discard it.
struct QuickEntryDraft: Identifiable, Equatable {
    let id = UUID()
    var day: Date
    var payload: QuickEntryPayload
    var title: String
    var detail: String
    /// Why it cannot be added; nil if it can.
    var problem: String?
    /// Something in it was not typed and has a default.
    var assumed = false
}

struct QuickEntryContext {
    var day: Date
    var now: Date
    var calendar: Calendar = .current
    /// Stored entries; only read.
    var sleep: [SleepEntry] = []
    var activities: [ActivityEntry] = []
    /// The rows of `day`.
    var sunlight: [SunlightEntry] = []
    var disabled: Set<WellbeingKind> = []
    var unit: MeasurementUnit = .metric
    var locale: Locale = .current
    var drinks: [DrinkTemplate] = NutritionDatabase.shared.drinks
}

enum QuickEntryMapper {
    private static let futureProblem = "That time is later than now."
    private static let defaultActivityMinutes = 30
    private static let defaultSunlightMinutes = 15

    static func map(_ items: [ParsedItem],
                    in context: QuickEntryContext) -> (drafts: [QuickEntryDraft], notAdded: [String]) {
        var drafts: [QuickEntryDraft] = []
        var notAdded: [String] = []
        var sleeps: [ParsedItem] = []
        var suns: [ParsedItem] = []

        for item in items {
            switch item.kind {
            case .sleep where !context.disabled.contains(.sleep):
                sleeps.append(item)
            case .sunlight where !context.disabled.contains(.sunlight):
                suns.append(item)
            case .activity where !context.disabled.contains(.activity):
                drafts.append(activity(item, context))
            case .drink:
                if let draft = drink(item, context) {
                    drafts.append(draft)
                } else {
                    notAdded.append(words(of: item))
                }
            default:
                notAdded.append(words(of: item))
            }
        }
        // A day has one night and one sunlight value.
        if !suns.isEmpty { drafts.insert(sunlight(suns, context), at: 0) }
        if !sleeps.isEmpty { drafts.insert(sleep(sleeps, context), at: 0) }
        return (drafts, notAdded)
    }

    /// The day's night that Add would change, a confirmed one before a suggestion.
    static func night(on day: Date, in entries: [SleepEntry], calendar: Calendar) -> SleepEntry? {
        entries
            .filter { $0.status != .dismissed && SleepRules.isNight($0) && $0.day(in: calendar) == day }
            .max {
                ($0.status == .confirmed ? 1 : 0, $0.asleepMinutes)
                    < ($1.status == .confirmed ? 1 : 0, $1.asleepMinutes)
            }
    }

    private static func words(of item: ParsedItem) -> String {
        let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? item.drinkName ?? item.activity ?? "something" : text
    }

    // MARK: - Times

    private enum ClockUse { case event, bed, wake }

    /// Minutes after midnight; nil if no usable hour was typed. A bare hour is read as
    /// the likelier half of the day for what it is.
    private static func clock(_ hour: Int?, _ minute: Int?, _ half: Meridiem?, _ use: ClockUse) -> Int? {
        guard var hour, (0...23).contains(hour) else { return nil }
        if let half, (1...12).contains(hour) {
            hour = hour % 12 + (half == .pm ? 12 : 0)
        } else if (1...12).contains(hour) {
            switch use {
            case .event: if (1...6).contains(hour) { hour += 12 }
            case .bed: if (7...11).contains(hour) { hour += 12 } else if hour == 12 { hour = 0 }
            case .wake: break
            }
        }
        let minute = minute.flatMap { (0...59).contains($0) ? $0 : nil } ?? 0
        return hour * 60 + minute
    }

    private static func date(_ minute: Int, on day: Date, _ calendar: Calendar) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)!
    }

    /// When the item happened on the shown day, or nil if it does not say.
    private static func eventTime(_ item: ParsedItem, _ context: QuickEntryContext) -> Date? {
        guard let minute = clock(item.hour, item.minute, item.meridiem, .event) else { return nil }
        let time = date(minute, on: context.day, context.calendar)
        // "at 8", typed in the morning about yesterday evening's half of the clock
        // A bare 12 is noon, never midnight.
        let bare = item.meridiem == nil && (1...11).contains(item.hour ?? 0)
        if bare, time > context.now {
            let other = date((minute + 720) % 1440, on: context.day, context.calendar)
            if other <= context.now { return other }
        }
        return time
    }

    private static func timeText(_ date: Date, _ context: QuickEntryContext) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: context.locale,
                                        calendar: context.calendar, timeZone: context.calendar.timeZone))
    }

    private static func duration(_ minutes: Int?) -> Int? {
        minutes.flatMap { $0 > 0 ? min($0, 1440) : nil }
    }

    // MARK: - Sleep

    private static func sleep(_ items: [ParsedItem], _ context: QuickEntryContext) -> QuickEntryDraft {
        let calendar = context.calendar
        let bed = items.lazy.compactMap { clock($0.bedHour, $0.bedMinute, $0.bedMeridiem, .bed) }.first
        let wake = items.lazy.compactMap { clock($0.wakeHour, $0.wakeMinute, $0.wakeMeridiem, .wake) }.first
        let length = items.lazy.compactMap { duration($0.minutes) }.first.map { Double($0) * 60 }
        let quality = items.lazy.compactMap(\.quality).first { (1...5).contains($0) }
        let typedTimes = bed != nil || wake != nil || length != nil

        let existing = night(on: context.day, in: context.sleep, calendar: calendar)
        var usual = SleepRules.usualTimes(from: context.sleep, calendar: calendar)
        if let existing {
            func minute(_ date: Date) -> Int {
                let clock = calendar.dateComponents([.hour, .minute], from: date)
                return clock.hour! * 60 + clock.minute!
            }
            usual = SleepClockTimes(bedMinute: minute(existing.start), wakeMinute: minute(existing.end))
        }
        let times = SleepClockTimes(bedMinute: bed ?? usual.bedMinute, wakeMinute: wake ?? usual.wakeMinute)
        var (start, end) = SleepRules.interval(for: times, wakeDay: context.day, calendar: calendar)
        if let existing {
            if bed == nil { start = existing.start }
            if wake == nil { end = existing.end }
        }
        if let length, bed == nil || wake == nil {
            if bed != nil {
                end = start.addingTimeInterval(length)
            } else {
                start = end.addingTimeInterval(-length)
            }
        }
        if existing == nil || typedTimes { end = min(end, context.now) }

        let problem = SleepRules.validate(start: start, end: end, quality: quality)?.message
        var detail = "\(timeText(start, context)) to \(timeText(end, context))"
        if let quality { detail += " · quality \(quality) of 5" }
        if existing != nil { detail += " · updates this night" }
        let assumed = existing == nil && (bed == nil || wake == nil)
        if assumed { detail += " · times assumed" }
        return QuickEntryDraft(
            day: context.day,
            payload: .sleep(start: start, end: end, quality: quality, typedTimes: typedTimes),
            title: "Sleep", detail: detail, problem: problem, assumed: assumed)
    }

    // MARK: - Activity

    private static func activityKind(_ item: ParsedItem) -> ActivityKind {
        // The typed words first; the provider's name only when nothing was typed, as it
        // has been seen to call a spin class yoga.
        let names = [item.text.isEmpty ? item.activity ?? "" : item.text.lowercased()]
        let stems: [(ActivityKind, [String])] = [
            (.walk, ["walk", "hike", "hiking"]), (.run, ["run", "ran", "jog"]),
            (.cycle, ["cycl", "bike", "biking", "spin"]), (.strength, ["strength", "gym", "weight", "lift"]),
            (.swim, ["swim", "swam"]), (.yoga, ["yoga"])
        ]
        for name in names {
            let words = name.split { !$0.isLetter }
            if let found = stems.first(where: { _, stems in
                words.contains { word in stems.contains { word.hasPrefix($0) } }
            }) {
                return found.0
            }
        }
        return .other
    }

    private static func activity(_ item: ParsedItem, _ context: QuickEntryContext) -> QuickEntryDraft {
        let kind = activityKind(item)
        let typed = duration(item.minutes)
        let usual = ActivityRules.usual(from: context.activities, now: context.now, calendar: context.calendar)
        let minutes = typed ?? usual.first { $0.kind == kind }?.minutes ?? defaultActivityMinutes
        let time = eventTime(item, context)
        let start = time ?? ActivityRules.startTime(
            for: kind, minutes: minutes, day: context.day, history: context.activities,
            now: context.now, calendar: context.calendar)

        var detail = "\(minutes) min"
        if typed == nil { detail += " (assumed)" }
        if let time {
            detail += " · \(timeText(time, context))"
        } else if context.calendar.isDate(context.day, inSameDayAs: context.now) {
            detail += " · ending now (assumed)"
        } else {
            detail += " · \(timeText(start, context)) (assumed)"
        }
        return QuickEntryDraft(
            day: context.day,
            payload: .activity(kind: kind, minutes: minutes, start: start, typedStart: time != nil),
            title: kind.rawValue.capitalized, detail: detail,
            problem: start > context.now ? futureProblem : nil,
            assumed: typed == nil || time == nil)
    }

    // MARK: - Sunlight

    private static func sunlight(_ items: [ParsedItem], _ context: QuickEntryContext) -> QuickEntryDraft {
        var total = 0
        var assumed = false
        for item in items {
            if let minutes = item.minutes, minutes >= 0 {
                total += min(minutes, 1440)
            } else {
                total += defaultSunlightMinutes
                assumed = true
            }
        }
        total = min(total, 1440)
        var detail = "\(total) min"
        if assumed { detail += " (assumed)" }
        if let current = SunlightRules.value(of: context.sunlight) {
            detail += " · replaces \(current.minutes) min"
        }
        return QuickEntryDraft(day: context.day, payload: .sunlight(minutes: total),
                               title: "Sunlight", detail: detail, assumed: assumed)
    }

    // MARK: - Drinks

    private static let aliases = [
        "water": "Water", "coke": "Coca-Cola", "cola": "Coca-Cola", "diet coke": "Diet Cola",
        "coke zero": "Diet Cola", "coffee": "Coffee (Black)", "black coffee": "Coffee (Black)",
        "tea": "Tea (Unsweetened)", "beer": "Beer (Regular)", "light beer": "Beer (Light)",
        "wine": "Wine (Red)", "red wine": "Wine (Red)", "white wine": "Wine (White)",
        "juice": "Orange Juice", "milk": "Milk (Whole)", "decaf": "Decaf Coffee", "whisky": "Whiskey"
    ]

    /// Only a known name: nutrition and caffeine are never made up.
    static func template(named name: String, in drinks: [DrinkTemplate]) -> DrinkTemplate? {
        var name = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(
            of: "^(?:(?:a|an|the|one|two|three|some)\\s+)?(?:(?:cups?|glass(?:es)?|pints?|cans?|bottles?|mugs?|shots?)\\s+of\\s+)?",
            with: "", options: .regularExpression)
        var names = [name]
        if name.hasSuffix("s") { names.append(String(name.dropLast())) }
        for name in names {
            let wanted = (aliases[name] ?? name).lowercased()
            if let template = drinks.first(where: { $0.name.lowercased() == wanted }) {
                return template
            }
        }
        return nil
    }

    private static func defaultVolume(of template: DrinkTemplate) -> Double {
        let usual = categoryVolume(of: template)
        // A small drink (doppio, macchiato) never comes by the cup.
        if let first = template.servings.first, template.servings.allSatisfy({ $0.ml < usual }) {
            return first.ml
        }
        return usual
    }

    private static func categoryVolume(of template: DrinkTemplate) -> Double {
        switch template.name {
        case "Espresso": return 30
        case "Coca-Cola", "Diet Cola", "Sprite", "Protein Shake": return 330
        default: break
        }
        switch template.category {
        case "Coffee", "Tea": return 240
        case "Beer": return 330
        case "Wine": return 150
        case "Spirits": return 44
        case "Cocktail": return 200
        default: return 250
        }
    }

    private static func drink(_ item: ParsedItem, _ context: QuickEntryContext) -> QuickEntryDraft? {
        guard let template = template(named: item.drinkName ?? item.text, in: context.drinks) else {
            return nil
        }
        let typed = item.volumeMl.flatMap { $0 > 0 ? Double(min($0, 2000)) : nil }
        let volume = typed ?? defaultVolume(of: template)
        let quantity = min(max(item.quantity ?? 1, 1), 10)
        let calendar = context.calendar
        let isToday = calendar.isDate(context.day, inSameDayAs: context.now)
        let typedTime = eventTime(item, context)
        // "this morning" says roughly when; without even that, now or midday.
        var assumedTime = item.dayPartHour.map { date($0 * 60, on: context.day, calendar) }
            ?? (isToday ? context.now : date(12 * 60, on: context.day, calendar))
        if isToday { assumedTime = min(assumedTime, context.now) }
        let time = typedTime ?? assumedTime

        var amount = context.unit == .imperial
            ? String(format: "%.1f", locale: context.locale, volume * 0.033814)
            : String(format: "%.0f", volume)
        amount += " \(context.unit.volumeUnit)"
        if quantity > 1 { amount = "\(quantity) × \(amount)" }
        if typed == nil { amount += " (assumed)" }
        return QuickEntryDraft(
            day: context.day,
            payload: .drink(template: template, quantity: quantity, volumeMl: volume, time: time),
            title: template.name,
            detail: "\(amount) · \(timeText(time, context))" + (typedTime == nil ? " (assumed)" : ""),
            problem: time > context.now ? futureProblem : nil,
            assumed: typed == nil || typedTime == nil)
    }
}
