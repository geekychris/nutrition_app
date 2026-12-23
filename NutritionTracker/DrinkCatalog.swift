import Foundation

struct Serving: Codable, Hashable {
    var label: String
    var ml: Double
}

/// A drink that can be picked: values are per 100 ml.
struct DrinkTemplate: Identifiable, Hashable, Codable {
    var name: String
    var nutritionPer100ml: NutritionInfo
    var category: String
    var sugarPer100ml: Double? = nil
    var fatPer100ml: Double? = nil
    var alcoholPercent: Double? = nil      // % ABV
    var caffeineMgPer100ml: Double? = nil  // nil = unknown, 0 = none
    var synonyms: [String] = []
    var servings: [Serving] = []
    var source: String = ""
    var alcoholicOverride: Bool? = nil
    /// The numbers are what the user recorded, so a catalog drink of the same name must not replace them.
    var userEdited: Bool? = nil

    var id: String { name }

    var isAlcoholic: Bool { alcoholicOverride ?? ((alcoholPercent ?? 0) > 0.5) }

    func caffeineMg(forVolumeMl ml: Double) -> Double? {
        caffeineMgPer100ml.map { $0 * ml / 100 }
    }
}

enum DrinkCategory {
    static let all = ["Coffee", "Tea", "Soda", "Energy", "Sports", "Juice", "Smoothie", "Milk",
                      "Plant Milk", "Protein", "Kombucha", "Water", "Beer", "Wine", "Spirits",
                      "Cocktail", "Hard Seltzer", "Other"]

    /// The first serving is the one preselected.
    static func defaultServings(_ category: String) -> [Serving] {
        let list: [(String, Double)]
        switch category {
        case "Coffee", "Tea":
            list = [("Cup", 240), ("Mug", 300), ("Short", 237), ("Tall", 355), ("Grande", 473), ("Venti", 591)]
        case "Soda": list = [("Can", 355), ("Bottle", 500), ("Glass", 240)]
        case "Energy": list = [("Small can", 250), ("Can", 355), ("Large can", 473)]
        case "Sports": list = [("Bottle", 591), ("Small bottle", 500), ("Cup", 240)]
        case "Juice": list = [("Glass", 240), ("Small", 150), ("Bottle", 355)]
        case "Smoothie": list = [("Cup", 240), ("Medium", 473)]
        case "Milk", "Plant Milk": list = [("Cup", 240), ("Glass", 300), ("Splash", 30)]
        case "Protein": list = [("Bottle", 330), ("Cup", 240)]
        case "Kombucha": list = [("Bottle", 473), ("Cup", 240)]
        case "Water": list = [("Glass", 240), ("Bottle", 500), ("Can", 355)]
        case "Beer": list = [("Can", 355), ("Pint", 473), ("Bottle", 330)]
        case "Wine": list = [("Glass", 150), ("Large glass", 250), ("Bottle", 750)]
        case "Spirits": list = [("Shot", 44), ("Small shot", 30), ("Double", 88)]
        case "Cocktail": list = [("Cocktail", 120), ("Tall glass", 240)]
        case "Hard Seltzer": list = [("Can", 355)]
        default: list = [("Cup", 240)]
        }
        return list.map { Serving(label: $0.0, ml: $0.1) }
    }
}

/// Reads dataset/DRINKS.csv and searches drinks.
enum DrinkCatalog {
    static func parse(_ csv: String) -> (drinks: [DrinkTemplate], errors: [String]) {
        var drinks: [DrinkTemplate] = []
        var errors: [String] = []
        var seen = Set<String>()
        // Splitting on newline characters also handles CRLF, which Swift treats as one character.
        var lines = csv.split(whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return ([], ["empty file"]) }
        let header = NutritionDatabase.parseCSVRow(lines.removeFirst())
        let columns = Dictionary(header.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let values = NutritionDatabase.parseCSVRow(line)
            let row = index + 2
            func text(_ column: String) -> String {
                guard let i = columns[column], i < values.count else { return "" }
                return values[i].trimmingCharacters(in: .whitespaces)
            }
            var problems: [String] = []
            func number(_ column: String, required: Bool = false) -> Double? {
                let raw = text(column)
                if raw.isEmpty {
                    if required { problems.append("missing \(column)") }
                    return nil
                }
                guard let value = Double(raw), value.isFinite, value >= 0 else {
                    problems.append("bad \(column)")
                    return nil
                }
                return value
            }

            let name = text("name")
            let category = text("category")
            if name.isEmpty { problems.append("missing name") }
            if !DrinkCategory.all.contains(category) { problems.append("missing or unknown category") }
            let calories = number("calories", required: true)
            let carbs = number("carbs", required: true)
            let protein = number("protein", required: true)
            var servings: [Serving] = []
            for spec in text("servings").split(separator: "|") {
                let parts = spec.split(separator: "=")
                if parts.count == 2, let ml = Double(parts[1]), ml > 0 {
                    servings.append(Serving(label: String(parts[0]), ml: ml))
                } else {
                    problems.append("bad serving \(spec)")
                }
            }
            let sugar = number("sugar")
            let fat = number("fat")
            let caffeine = number("caffeine")
            let alcohol = number("alcohol")
            if !name.isEmpty, seen.contains(name.lowercased()) { problems.append("duplicate name") }

            guard problems.isEmpty, let calories, let carbs, let protein else {
                errors.append("row \(row) \(name): \(problems.joined(separator: ", "))")
                continue
            }
            seen.insert(name.lowercased())
            drinks.append(DrinkTemplate(
                name: name,
                nutritionPer100ml: NutritionInfo(carbohydrates: carbs, protein: protein, calories: calories),
                category: category,
                sugarPer100ml: sugar,
                fatPer100ml: fat,
                alcoholPercent: alcohol,
                caffeineMgPer100ml: caffeine,
                synonyms: text("synonyms").split(separator: "|").map(String.init),
                servings: servings.isEmpty ? DrinkCategory.defaultServings(category) : servings,
                source: text("source")))
        }
        return (drinks, errors)
    }

    // MARK: - Search

    private static let sizeWords: Set<String> = ["short", "tall", "grande", "venti"]

    /// Lowercased words, without accents or punctuation.
    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Partial-name and synonym search, best matches first. An empty query returns everything.
    static func search(_ query: String, in drinks: [DrinkTemplate]) -> [DrinkTemplate] {
        let tokens = words(query)
        if tokens.isEmpty { return query.trimmingCharacters(in: .whitespaces).isEmpty ? drinks : [] }
        let phrase = tokens.joined(separator: " ")
        let compact = tokens.joined()

        func rank(_ drink: DrinkTemplate) -> Int? {
            let names = ([drink.name] + drink.synonyms).map { words($0) }
            let spaced = names.map { $0.joined(separator: " ") }
            let joined = names.map { $0.joined() }
            if spaced[0] == phrase || joined[0] == compact { return 0 }
            if spaced.dropFirst().contains(phrase) || joined.dropFirst().contains(compact) { return 1 }
            let compactPrefix = compact.count >= 4
            if spaced[0].hasPrefix(phrase) || (compactPrefix && joined[0].hasPrefix(compact)) { return 2 }
            if spaced.dropFirst().contains(where: { $0.hasPrefix(phrase) })
                || (compactPrefix && joined.dropFirst().contains(where: { $0.hasPrefix(compact) })) { return 3 }
            let allWords = names.flatMap { $0 }
            let everyToken = tokens.allSatisfy { token in
                // "lattes" finds "latte".
                let singular = token.count >= 4 && token.hasSuffix("s") ? String(token.dropLast()) : token
                return allWords.contains {
                    $0.hasPrefix(token) || $0 == singular || (token.count >= 4 && $0.contains(token))
                }
            }
            return everyToken ? 4 : nil
        }

        var hits: [(drink: DrinkTemplate, rank: Int)] = []
        for drink in drinks {
            if let value = rank(drink) { hits.append((drink, value)) }
        }
        hits.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.drink.name.count != b.drink.name.count { return a.drink.name.count < b.drink.name.count }
            return a.drink.name.localizedCaseInsensitiveCompare(b.drink.name) == .orderedAscending
        }
        // "short latte" is a latte: drop the size if nothing matches with it.
        let unsized = tokens.filter { !sizeWords.contains($0) }
        if hits.isEmpty, !unsized.isEmpty, unsized.count < tokens.count {
            return search(unsized.joined(separator: " "), in: drinks)
        }
        return hits.map(\.drink)
    }
}
