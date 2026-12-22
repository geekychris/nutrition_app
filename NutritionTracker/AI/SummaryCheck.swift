import Foundation

/// Decides whether a model's summary may be shown. Deliberately strict: a rejection
/// only means the template text is shown instead.
///
/// It cannot tell that a figure was moved to another finding, or that "more" became "less".
enum SummaryCheck {
    static let bannedStems = [
        "caus", "because", "leads to", "led to", "due to", "results in", "should", "recommend",
        "consider", "avoid", "try to", "improv", "diagnos", "disorder", "insomnia", "treat",
        "doctor", "medical"
    ]

    private static let numberWords = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundreds?", "thousands?", "half", "halved", "halves", "quarters?", "thirds?", "double[ds]?",
        "doubling", "triple[ds]?", "twice", "dozens?", "couple", "percent", "per cent"
    ]

    static func accepts(_ text: String, facts: String) -> Bool {
        guard (2...4).contains(sentenceCount(text)) else { return false }
        let lowercased = text.lowercased()
        guard bannedStems.allSatisfy({ matches("\\b" + $0, in: lowercased).isEmpty }),
              matches("\\b(?:" + numberWords.joined(separator: "|") + ")\\b", in: lowercased).isEmpty,
              !text.contains("%"),
              !text.unicodeScalars.contains(where: isOtherNumeral)
        else { return false }
        return numbers(in: text).isSubset(of: numbers(in: facts))
            && clockTimes(in: text).isSubset(of: clockTimes(in: facts))
    }

    /// A full stop inside "0.8" or "9:10" does not end a sentence.
    static func sentenceCount(_ text: String) -> Int {
        text.replacingOccurrences(of: "[.!?]+(?=\\s|$)", with: "\u{0}", options: .regularExpression)
            .split(separator: "\u{0}")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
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
