import Foundation

/// Reads the values in a typed sentence: times, durations, sleep quality, amounts and
/// drink names. A model only says what kind of thing a clause is; it is never trusted
/// for a figure, because the on-device model often drops or misplaces them.
enum TypedWords {
    // MARK: - Clauses

    /// "slept badly, coke at 4" is two clauses.
    static func clauses(_ input: String) -> [String] {
        var text = input.replacingOccurrences(of: "’", with: "'")
        // Their full stops do not end a clause, and "between 10 and 6" is one.
        text = replace("\\b([ap])\\.\\s?m\\.?", in: text, with: "$1m")
        text = replace("\\bbetween\\s+([\\d:]+\\s*(?:[ap]m)?)\\s+and\\s+", in: text, with: "from $1 to ")
        let separator = "[;!?\\n]+|,(?!\\d)|\\.(?=\\s|$)|&|\\b(?:then|plus)\\b"
            + "|\\band\\b(?!\\s+(?:a\\s+)?(?:half|quarter)\\b)"
        let parts = replace(separator, in: text, with: "\u{0}")
            .split(separator: "\u{0}")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
        // "it was restless" says more about the clause before it.
        return parts.reduce(into: []) { clauses, part in
            if !clauses.isEmpty, has("^(?:it was|it went|which was|felt|feeling)\\b", part) {
                clauses[clauses.count - 1] += " " + part
            } else {
                clauses.append(part)
            }
        }
    }

    // MARK: - Items

    /// What a provider made of `clause`, with every value taken from the typed words.
    static func items(from found: [ParsedItem], clause: String) -> [ParsedItem] {
        let whole = read(found.first ?? ParsedItem(kind: .other), words: clause)
        // A clause is one thing unless the provider found several that are all in it.
        let several = found.filter { !$0.text.isEmpty && clause.localizedCaseInsensitiveContains($0.text) }
        guard several.count > 1, Set(several.map { $0.text.lowercased() }).count > 1,
              whole.kind != .drink, whole.kind != .sleep else { return [whole] }
        return several.map { read($0, words: $0.text) }
    }

    private static func read(_ found: ParsedItem, words: String) -> ParsedItem {
        var item = ParsedItem(kind: found.kind, text: words, activity: found.activity)
        var text = normalised(words)

        item.volumeMl = takeVolume(&text)
        item.minutes = takeDuration(&text)
        let times = times(in: text)
        item.dayPartHour = dayPart(in: text)

        let phrase = drinkPhrase(text)
        let isDrink = QuickEntryMapper.template(named: phrase, in: NutritionDatabase.shared.drinks) != nil
        let isSleep = has("\\b(?:slept|sleep|sleeping|asleep|woke|woken|bedtime|went to bed|in bed|got up)\\b", text)
        let exercised = has("\\b(?:walked|ran|jogged|cycled|biked|swam|hiked)\\b", text)

        if isDrink {
            item.kind = .drink
        } else if has("\\b(?:nap|napped)\\b", text) {
            item.kind = .other
        } else if isSleep, !exercised {
            item.kind = .sleep
        } else if has("^(?:i\\s+)?(?:no|not|didn't|did not|skipped|missed|never)\\b", text) {
            item.kind = .other
        } else if exercised {
            item.kind = .activity
        } else if has("\\b(?:sun|sunlight|sunshine|sunbathed|sunbathing)\\b", text), item.kind != .activity || !hasActivityWord(text) {
            item.kind = .sunlight
        } else if !hasEvidence(for: item, text: text) {
            // The model has been seen to make up an entry from unrelated words.
            item.kind = .other
        }

        switch item.kind {
        case .drink:
            // The typed name, so that "ginger beer" is not taken for beer.
            item.drinkName = phrase.isEmpty ? found.drinkName : phrase
            item.quantity = quantity(in: text)
        case .sleep:
            item.quality = quality(in: text)
            assignSleepTimes(times, text: text, to: &item)
            return item
        default:
            break
        }
        if let time = times.first {
            (item.hour, item.minute, item.meridiem) = (time.hour, time.minute, time.half)
        }
        return item
    }

    /// Whether the words bear out what the provider says they are about. Sleep and sun
    /// words are recognised above, so what is left needs something else.
    private static func hasEvidence(for item: ParsedItem, text: String) -> Bool {
        switch item.kind {
        case .sleep:
            return has("\\b(?:night|rested|dozed|tossed|insomnia)\\b", text)
        case .sunlight:
            return has("\\b(?:outside|outdoors|daylight)\\b", text)
        case .activity:
            return item.minutes != nil || hasActivityWord(text) || has("\\b(?:did|went)\\b", text)
        case .drink, .other:
            return true
        }
    }

    private static func hasActivityWord(_ text: String) -> Bool {
        has("\\b(?:walk|hik|run|ran\\b|jog|cycl|bik|spin|gym|weight|lift|strength|swim|swam|yoga|play|class|training|workout|exercise|danc|row|climb|ski|pilates)", text)
    }

    // MARK: - Words to digits

    private static let numberWords = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
        "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "ninety": 90
    ]

    private static func normalised(_ words: String) -> String {
        var text = words.lowercased().replacingOccurrences(of: "’", with: "'")
        text = replace("\\bforty[- ]five\\b", in: text, with: "45")
        for (word, value) in numberWords {
            text = replace("\\b\(word)\\b", in: text, with: String(value))
        }
        let phrases = [
            ("\\bhalf an? hour\\b", "30 minutes"),
            ("\\b(?:a )?quarter of an hour\\b", "15 minutes"),
            ("\\ban? hour and a half\\b", "90 minutes"),
            ("\\b(\\d+) and a half hours?\\b", "$1.5 hours"),
            ("\\b(\\d+) hours? and a half\\b", "$1.5 hours"),
            ("\\ban hour\\b", "1 hour"),
            ("\\bhalf past (\\d+)\\b", "$1:30"),
            ("\\bquarter past (\\d+)\\b", "$1:15"),
            ("\\b(?:a )?couple(?: of)?\\b", "2"),
            ("\\bo'clock\\b", "")
        ]
        for (pattern, with) in phrases {
            text = replace(pattern, in: text, with: with)
        }
        return text
    }

    // MARK: - Amounts and durations

    private static func takeVolume(_ text: inout String) -> Int? {
        let pattern = "(\\d+(?:[.,]\\d+)?)\\s*(ml|cl|l|litres?|liters?|fl\\.? ?oz|oz|ounces?)\\b"
        guard let match = first(pattern, in: text), let value = double(match.groups[0]) else { return nil }
        text.replaceSubrange(match.range, with: " ")
        let unit = match.groups[1]
        let millilitres = unit == "ml" ? 1 : unit == "cl" ? 10 : unit.hasPrefix("l") ? 1000 : 29.5735
        return Int(min(value * millilitres, 100_000).rounded())
    }

    private static func takeDuration(_ text: inout String) -> Int? {
        var total: Double?
        let patterns: [(String, Double)] = [
            ("(\\d+(?:[.,]\\d+)?)\\s*(?:hours?|hrs?|h(?=\\d|\\b))", 60),
            ("(?:(?<=h)|(?<=hour )|(?<=hours ))\\s*(?:and )?(\\d{1,2})\\b(?!\\s*[:ap])(?:\\s*(?:minutes?|mins?)\\b)?", 1),
            ("(\\d+)[\\s-]*(?:minutes?|mins?)\\b", 1)
        ]
        for (pattern, scale) in patterns {
            guard let match = first(pattern, in: text), let value = double(match.groups[0]) else { continue }
            total = (total ?? 0) + value * scale
            // The hour's unit stays for the next pattern to look back at.
            text.replaceSubrange(match.range, with: scale == 60 ? "hour " : " ")
        }
        return total.map { Int(min($0, 100_000).rounded()) }
    }

    private static func quantity(in text: String) -> Int? {
        // A number that is not a clock time.
        let pattern = "(?<![\\d:.])(?<!at )(?<!around )(?<!about )(?<!by )(\\d+)(?![\\d:.]|\\s*[ap]m\\b)"
        return first(pattern, in: text).flatMap { Int($0.groups[0]) }
    }

    /// What is left of a clause about a drink once amounts, times and filler are gone.
    private static func drinkPhrase(_ text: String) -> String {
        let removals = [
            "\\b(?:at|around|about|by|@)\\s*\\d{1,2}(?:[:.]\\d{2})?\\s*(?:[ap]m)?\\b",
            "\\b\\d{1,2}(?:[:.]\\d{2})?\\s*[ap]m\\b", "\\b\\d{1,2}:\\d{2}\\b",
            "\\b(?:at|around|about) (?:noon|midday|midnight)\\b",
            "\\b(?:while|when|after|before|during)\\b.*$",
            "\\b(?:at|with|for|in|on) (?:the |my )?(?:lunch|lunchtime|dinner|breakfast|work|home|office|desk|friends|pub|bar|party|morning|afternoon|evening|night)\\b",
            "\\b(?:this (?:morning|afternoon|evening)|tonight|today|last thing)\\b",
            "\\b(?:i|i've|had|have|drank|drunk|got|also|just|another|some|more|a|an|the|my|of)\\b",
            "\\b(?:cups?|glass(?:es)?|pints?|cans?|bottles?|mugs?|shots?)\\b",
            "\\b(?:small|medium|large|big|tall|nice)\\b",
            "\\b\\d+\\b", "[^a-z\\- ()]"
        ]
        var phrase = text
        for pattern in removals {
            phrase = replace(pattern, in: phrase, with: " ")
        }
        return phrase.split(separator: " ").joined(separator: " ")
    }

    // MARK: - Times

    private struct Time {
        var hour: Int
        var minute: Int?
        var half: Meridiem?
        var position: String.Index
    }

    private static func times(in text: String) -> [Time] {
        let number = "(\\d{1,2})(?:[:.h](\\d{2}))?\\s*(am|pm)?"
        // "11 to 7", "at 4", "6:30", "8pm"
        let patterns = [
            "(?<![\\d:.])\(number)(?=\\s*(?:-|to|till|until)\\s*\\d)",
            "(?:\\b(?:at|around|about|by|till|until|to|from)|@|-)\\s*\(number)(?![\\d:.]|\\s*(?:km|k\\b|miles?|%))",
            "(?<![\\d:.])(\\d{1,2})[:.h](\\d{2})\\s*(am|pm)?(?!\\d)",
            "(?<![\\d:.])(\\d{1,2})()\\s*(am|pm)\\b"
        ]
        var found: [Time] = []
        for pattern in patterns {
            for match in all(pattern, in: text) {
                guard let hour = Int(match.groups[0]), hour <= 23 else { continue }
                // Where the digits are, so that one time is not found twice.
                let position = text[match.range].firstIndex(where: \.isNumber) ?? match.range.lowerBound
                guard !found.contains(where: { $0.position == position }) else { continue }
                found.append(Time(hour: hour, minute: Int(match.groups[1]),
                                  half: Meridiem(rawValue: match.groups[2]), position: position))
            }
        }
        for (word, hour, half) in [("noon|midday", 12, Meridiem.pm), ("midnight", 12, .am)] {
            if let match = first("\\b(?:\(word))\\b", in: text) {
                found.append(Time(hour: hour, minute: nil, half: half, position: match.range.lowerBound))
            }
        }
        return found.sorted { $0.position < $1.position }
    }

    /// Each time goes with the nearest word before it that says bed or waking; "from 11
    /// to 7" is both. A time with neither is left out.
    private static func assignSleepTimes(_ times: [Time], text: String, to item: inout ParsedItem) {
        var bed: Time?
        var wake: Time?
        if times.count >= 2, has("\\d\\s*(?:[ap]m)?\\s*(?:-|to|till|until)\\s*\\d", text) {
            (bed, wake) = (times[0], times[1])
        } else {
            let bedWords = "bed|bedtime|asleep|slept at|sleep at|turned in|lights out"
            let wakeWords = "woke|woken|wake|got up|up at|awake|alarm|slept (?:until|till)|slept in (?:until|till)"
            for time in times {
                let before = String(text[..<time.position])
                let lastBed = all("\\b(?:\(bedWords))\\b", in: before).last?.range.lowerBound
                let lastWake = all("\\b(?:\(wakeWords))\\b", in: before).last?.range.lowerBound
                if let lastWake, lastBed.map({ lastWake >= $0 }) ?? true {
                    wake = wake ?? time
                } else if lastBed != nil {
                    bed = bed ?? time
                }
            }
        }
        (item.bedHour, item.bedMinute, item.bedMeridiem) = (bed?.hour, bed?.minute, bed?.half)
        (item.wakeHour, item.wakeMinute, item.wakeMeridiem) = (wake?.hour, wake?.minute, wake?.half)
    }

    /// A rough hour for "this morning" and the like; shown as assumed.
    private static func dayPart(in text: String) -> Int? {
        let parts = [("morning|breakfast", 8), ("lunch|lunchtime", 12), ("afternoon", 15),
                     ("evening|tonight|dinner", 19)]
        return parts.first { has("\\b(?:\($0.0))\\b", text) }?.1
    }

    // MARK: - Sleep quality

    private static func quality(in text: String) -> Int? {
        let text = replace("\\bas well\\b", in: text, with: " ")
        let scale: [(String, Int)] = [
            ("(?:not|[a-z]*n't) (?:too |that )?bad", 3),
            ("(?:not|[a-z]*n't(?: sleep)?|never slept) (?:very |that |too |so |all that )?(?:well|good|great)", 2),
            ("(?:very|really|so) (?:badly|bad|poorly|poor)|terribl[ey]|awful(?:ly)?|horribl[ey]|dreadful(?:ly)?", 1),
            ("badly|bad|poorly|poor|rough|restless(?:ly)?|broken|fitful(?:ly)?", 2),
            ("ok|okay|alright|fine|so-so|average", 3),
            ("(?:very|really|so) (?:well|good)|great|amazing(?:ly)?|excellent|brilliant(?:ly)?|fantastic|like a log", 5),
            ("well|good|soundly", 4)
        ]
        return scale.first { has("\\b(?:\($0.0))\\b", text) }?.1
    }

    // MARK: - Patterns

    private struct Match {
        var range: Range<String.Index>
        /// Empty where a group did not take part.
        var groups: [String]
    }

    private static func all(_ pattern: String, in text: String) -> [Match] {
        // The patterns are built from constants above.
        let expression = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { result in
            guard let range = Range(result.range, in: text) else { return nil }
            let groups = (1..<result.numberOfRanges).map { index in
                Range(result.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
            return Match(range: range, groups: groups)
        }
    }

    private static func first(_ pattern: String, in text: String) -> Match? {
        all(pattern, in: text).first
    }

    private static func has(_ pattern: String, _ text: String) -> Bool {
        first(pattern, in: text) != nil
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
    }

    private static func double(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }
}
