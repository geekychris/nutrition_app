import Foundation

/// The drink being added: what was picked, how much, and the editable numbers.
struct DrinkDraft {
    enum Field { case carbs, protein, calories, caffeine }

    /// nil for a custom drink. Edits to its numbers are kept here per 100 ml.
    private(set) var template: DrinkTemplate?
    var name: String
    private(set) var volumeMl: Double?
    private(set) var servingLabel: String?
    private(set) var carbs = ""
    private(set) var protein = ""
    private(set) var calories = ""
    private(set) var caffeine = ""  // Blank means unknown
    var isAlcoholic: Bool { didSet { if isAlcoholic != oldValue { edited = true } } }
    var time: Date
    private(set) var edited = false

    var isCustom: Bool { template == nil }

    var servings: [Serving] {
        template?.servings ?? DrinkCategory.defaultServings("Other")
    }

    /// A custom drink: nothing is filled in.
    init(customNamed name: String = "", time: Date) {
        self.name = name
        self.time = time
        isAlcoholic = false
        edited = true
    }

    /// A picked drink, at the last serving used or else its first one.
    init(template: DrinkTemplate, volumeMl: Double? = nil, servingLabel: String? = nil, time: Date) {
        self.template = template
        name = template.name
        self.time = time
        isAlcoholic = template.isAlcoholic
        if let volumeMl {
            self.volumeMl = volumeMl
            self.servingLabel = servingLabel
        } else if let first = template.servings.first ?? DrinkCategory.defaultServings(template.category).first {
            self.volumeMl = first.ml
            self.servingLabel = first.label
        }
        recalculate()
    }

    mutating func select(_ serving: Serving) {
        servingLabel = serving.label
        volumeMl = serving.ml
        recalculate()
    }

    /// A volume typed in the user's unit.
    mutating func setVolumeText(_ text: String, unit: MeasurementUnit) {
        servingLabel = nil
        let value = Self.parse(text)
        volumeMl = value.map { unit == .imperial ? SettingsManager.shared.fluidOuncesToMl($0) : $0 }
        recalculate()
    }

    /// A number typed by the user. On a picked drink it then scales with the serving.
    mutating func set(_ field: Field, _ text: String) {
        switch field {
        case .carbs: carbs = text
        case .protein: protein = text
        case .calories: calories = text
        case .caffeine: caffeine = text
        }
        edited = true
        guard template != nil, let ml = volumeMl, ml > 0 else { return }
        let per100 = Self.parse(text).map { $0 * 100 / ml }
        switch field {
        case .carbs: if let per100 { template?.nutritionPer100ml.carbohydrates = per100 }
        case .protein: if let per100 { template?.nutritionPer100ml.protein = per100 }
        case .calories: if let per100 { template?.nutritionPer100ml.calories = per100 }
        case .caffeine:
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                template?.caffeineMgPer100ml = nil
            } else if let per100 {
                template?.caffeineMgPer100ml = per100
            }
        }
    }

    private mutating func recalculate() {
        guard let template, let ml = volumeMl, ml > 0 else { return }
        let ratio = ml / 100
        carbs = String(format: "%.1f", template.nutritionPer100ml.carbohydrates * ratio)
        protein = String(format: "%.1f", template.nutritionPer100ml.protein * ratio)
        calories = String(format: "%.0f", template.nutritionPer100ml.calories * ratio)
        caffeine = template.caffeineMg(forVolumeMl: ml).map { String(format: "%.0f", $0) } ?? ""
    }

    /// A non-negative number, accepting a decimal comma.
    static func parse(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (volumeMl ?? 0) > 0
            && Self.parse(carbs) != nil
            && Self.parse(protein) != nil
            && Self.parse(calories) != nil
            && Drink.parseCaffeine(caffeine).valid
    }

    func makeDrink() -> Drink? {
        guard isValid, let ml = volumeMl, let carbs = Self.parse(carbs),
              let protein = Self.parse(protein), let calories = Self.parse(calories) else { return nil }
        return Drink(name: name.trimmingCharacters(in: .whitespaces),
                     volume: ml,
                     nutrition: NutritionInfo(carbohydrates: carbs, protein: protein, calories: calories),
                     isAlcoholic: isAlcoholic,
                     timestamp: time,
                     caffeineMg: Drink.parseCaffeine(caffeine).mg)
    }

    /// This drink as a template, for recents, favorites and My Drinks.
    func snapshot() -> DrinkTemplate? {
        if var template {
            if isAlcoholic != template.isAlcoholic { template.alcoholicOverride = isAlcoholic }
            return template
        }
        guard let drink = makeDrink() else { return nil }
        let ratio = 100 / drink.volume
        return DrinkTemplate(
            name: drink.name,
            nutritionPer100ml: NutritionInfo(carbohydrates: drink.carbohydrates * ratio,
                                             protein: drink.protein * ratio,
                                             calories: drink.calories * ratio),
            category: "Other",
            caffeineMgPer100ml: drink.caffeineMg.map { $0 * ratio },
            servings: DrinkCategory.defaultServings("Other"),
            source: "Custom",
            alcoholicOverride: isAlcoholic)
    }

    /// One line, e.g. "Grande Oat Latte · 190 kcal · 150 mg caffeine".
    func summary(_ settings: SettingsManager) -> String {
        let amount = servingLabel ?? volumeMl.map { settings.formatVolumeWithUnit($0) }
        var parts = [[amount, name].compactMap { $0 }.joined(separator: " ")]
        if let kcal = Self.parse(calories) { parts.append("\(String(format: "%.0f", kcal)) kcal") }
        let parsed = Drink.parseCaffeine(caffeine)
        if let mg = parsed.mg {
            if mg.rounded() > 0 { parts.append("\(String(format: "%.0f", mg)) mg caffeine") }
        } else if parsed.valid {
            parts.append("caffeine unknown")
        }
        return parts.joined(separator: " · ")
    }
}
