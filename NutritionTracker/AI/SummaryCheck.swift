import Foundation

/// Decides whether a model's summary may be shown. Deliberately strict: a rejection
/// only means the template text is shown instead.
///
/// It is a filter over wording, not an understanding of it: advice or a cause phrased
/// in a way not listed here can still pass.
enum SummaryCheck {
    /// Each is matched from the start of a word.
    static let bannedPatterns = [
        // Causes and effects
        "caus", "because", "lead(?:s|ing)? to\\b", "led to\\b", "due to\\b", "result(?:s|ed|ing)?\\b",
        "thanks to\\b", "reduc", "mak(?:es?|ing)\\b", "made\\b", "affect", "effect", "impact",
        "influenc", "contribut", "lower(?:s|ed|ing)\\b", "lower your\\b", "rais(?:es?|ed|ing)\\b",
        "cost(?:s|ing)?\\b", "help", "hurt", "harm", "worsen", "disrupt", "boost", "cuts?\\b",
        "cutting\\b", "why\\b", "explain", "giv(?:es?|ing)\\b", "gave\\b", "keep(?:s|ing)?\\b",
        "kept\\b",
        // Advice
        "should", "recommend", "consider", "avoid", "try", "tri(?:es|ed)\\b", "improv", "suggest",
        "advis", "may (?:want|wish|need)\\b", "you may\\b", "might\\b", "could\\b", "would\\b",
        "must\\b", "ought\\b", "need", "want to\\b", "aim", "limit", "better (?:to|off|if)\\b",
        "(?:had|'d) better\\b", "remember", "make sure\\b", "important", "good idea\\b",
        "health", "benefit", "worth\\b", "start", "stop", "drink(?:ing)? (?:less|more|fewer)\\b",
        // Diagnosis
        "diagnos", "disorder", "insomnia", "apnea", "anxiety", "depress", "treat", "doctor", "medical"
    ]

    /// A sentence that opens with one of these is an instruction.
    private static let imperatives =
        "^\\W*(?:drink|go|get|keep|cut|skip|switch|have|take|stick|set|eat|move|finish|swap|reduce|limit)\\b"

    /// Amounts said without digits; allowed only where the findings say the same.
    private static let spelledAmounts =
        "\\b(?:(?:an?|one|another) (?:extra |whole |full )(?:hour|day|week|month|night|point|minute|year)s?"
        + "|an hour|a (?:minute|point|week|month|year)|(?:one|another) (?:hour|day|night))\\b(?: \\w+)?"

    private static let numberWords = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundreds?", "thousands?", "half", "halved", "halves", "quarters?", "thirds?", "double[ds]?",
        "doubling", "triple[ds]?", "twice", "dozens?", "couple", "percent", "per cent", "once",
        "\\w+fold", "quadrupl\\w*", "quintupl\\w*", "times (?:as|more|less|longer)"
    ]

    static func accepts(_ text: String, facts: String) -> Bool {
        let sentences = sentences(in: text)
        guard (2...4).contains(sentences.count) else { return false }
        let lowercased = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let known = facts.lowercased()
        guard bannedPatterns.allSatisfy({ matches("\\b" + $0, in: lowercased).isEmpty }),
              sentences.allSatisfy({ matches(imperatives, in: $0.lowercased()).isEmpty }),
              matches("\\b(?:" + numberWords.joined(separator: "|") + ")\\b", in: lowercased).isEmpty,
              matches(spelledAmounts, in: lowercased).allSatisfy(known.contains),
              !text.contains("%"),
              !text.unicodeScalars.contains(where: isOtherNumeral)
        else { return false }
        return numbers(in: text).isSubset(of: numbers(in: facts))
            && clockTimes(in: text).isSubset(of: clockTimes(in: facts))
            && sentences.allSatisfy { belongs($0, to: facts) }
    }

    /// A full stop inside "0.8" or "9:10" does not end a sentence.
    static func sentenceCount(_ text: String) -> Int {
        sentences(in: text).count
    }

    private static func sentences(in text: String) -> [String] {
        text.replacingOccurrences(of: "[.!?]+(?=\\s|$)", with: "\u{0}", options: .regularExpression)
            .split(separator: "\u{0}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - One finding per sentence

    private static let factors = [
        "caffeine|coffee", "alcohol|alcoholic|wine|beer", "meals?|dinner|supper|eat|eats|eating|ate",
        "activity|active|exercise|exercising", "sun|sunlight|sunshine", "stress|stressed|stressful",
        "bedtime|to bed"
    ]
    private static let outcomes = ["sleep|slept|sleeping", "quality", "stress|stressed|stressful"]
    /// Not the "more than 200 mg" or "higher stress" that name the days compared.
    private static let directions = [
        "less(?! than)|shorter|fewer|lower(?! than)|worse|poorer|decreased?|dropped",
        "longer|higher(?! stress)|better|increased?|more(?! than| caffeine| activity| sunlight| active| alcohol)"
    ]

    private static func present(_ patterns: [String], in text: String) -> Set<Int> {
        Set(patterns.indices.filter { !matches("\\b(?:" + patterns[$0] + ")\\b", in: text).isEmpty })
    }

    private static func measures(in text: String) -> Set<String> {
        Set(matches("\\d+(?:[.,]\\d+)?[\\s-]*(?:minute|point|mg\\b|kcal)", in: text)
            .map { $0.filter { !$0.isWhitespace && $0 != "-" } })
    }

    /// Whether everything the sentence says about can be found in one line of the facts
    /// (the first line names the period, each other line is one finding). This stops a
    /// figure or a direction moving from one finding to another.
    private static func belongs(_ sentence: String, to facts: String) -> Bool {
        let sentence = sentence.lowercased()
        let lines = facts.lowercased().components(separatedBy: "\n")
        let period = lines.count > 1 ? numbers(in: lines[0]) : []
        let figures = numbers(in: sentence).subtracting(period)
        let named = present(factors, in: sentence)
        let about = present(outcomes, in: sentence)
        let way = present(directions, in: sentence)
        // "17 days" must not become "17 minutes".
        let measures = self.measures(in: sentence)
        if figures.isEmpty, named.isEmpty, about.isEmpty, way.isEmpty { return true }

        return lines.contains { line in
            // The factor the finding is about, not one only mentioned beside it.
            let title = String(line.prefix { $0 != "." })
            let main = present(factors, in: title)
            return figures.isSubset(of: numbers(in: line))
                && measures.isSubset(of: self.measures(in: line))
                && named.isSubset(of: present(factors, in: line))
                && (named.isEmpty || main.isEmpty || !named.isDisjoint(with: main))
                && about.isSubset(of: present(outcomes, in: line))
                && way.isSubset(of: present(directions, in: line))
        }
    }

    private static func numbers(in text: String) -> Set<String> {
        Set(matches("\\d+(?:[.,:]\\d+)*", in: text))
    }

    /// "3 pm" and "3 am" hold the same number but are not the same figure.
    private static func clockTimes(in text: String) -> Set<String> {
        Set(matches("\\d+(?::\\d+)?\\s*[ap]\\.?m\\b", in: text.lowercased())
            .map { $0.filter { !$0.isWhitespace && $0 != "." } })
    }

    /// "½", "²" and the like: numbers that are not written with digits.
    private static func isOtherNumeral(_ scalar: Unicode.Scalar) -> Bool {
        guard let type = scalar.properties.numericType else { return false }
        return type != .decimal
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        // The patterns are constants above.
        let expression = try! NSRegularExpression(pattern: pattern)
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}
