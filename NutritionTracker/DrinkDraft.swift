import Foundation

/// The drink being added: what was picked, how much, and the editable numbers.
struct DrinkDraft {
    enum Field { case carbs, protein, calories, caffeine }

    /// nil for a custom drink.
    let template: DrinkTemplate?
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
        template = nil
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

    /// A number typed by the user. Picking another serving or volume replaces it.
    mutating func set(_ field: Field, _ text: String) {
        switch field {
        case .carbs: carbs = text
        case .protein: protein = text
        case .calories: calories = text
        case .caffeine: caffeine = text
        }
        edited = true
    }

    private mutating func recalculate() {
        guard let template, let ml = volumeMl, ml > 0 else { return }
        let ratio = ml / 100
        carbs = String(format: "%.1f", template.nutritionPer100ml.carbohydrates * ratio)
        protein = String(format: "%.1f", template.nutritionPer100ml.protein * ratio)
        calories = String(format: "%.0f", template.nutritionPer100ml.calories * ratio)
        caffeine = template.caffeineMg(forVolumeMl: ml).map { String(format: "%.0f", $0) } ?? ""
        edited = false
    }

    /// A non-negative number, accepting a decimal comma.
    static func parse(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Carbohydrates and protein may be left blank, meaning none.
    private static func macro(_ text: String) -> Double? {
        text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : parse(text)
    }

    var isValid: Bool { makeDrink() != nil }

    func makeDrink() -> Drink? {
        let name = name.trimmingCharacters(in: .whitespaces)
        let parsedCaffeine = Drink.parseCaffeine(caffeine)
        guard !name.isEmpty, let ml = volumeMl, ml > 0, let carbs = Self.macro(carbs),
              let protein = Self.macro(protein), let calories = Self.parse(calories),
              parsedCaffeine.valid else { return nil }
        return Drink(name: name,
                     volume: ml,
                     nutrition: NutritionInfo(carbohydrates: carbs, protein: protein, calories: calories),
                     isAlcoholic: isAlcoholic,
                     timestamp: time,
                     caffeineMg: parsedCaffeine.mg)
    }

    /// This drink as a template, for favorites and My Drinks. Includes what the user edited.
    func snapshot() -> DrinkTemplate? {
        if var template, !edited || !isValid {
            if isAlcoholic != template.isAlcoholic { template.alcoholicOverride = isAlcoholic }
            return template
        }
        guard let drink = makeDrink() else { return nil }
        return DrinkTemplate.per100ml(of: drink, like: template)
    }

    static let ownServingLabel = "My serving"

    /// The snapshot for My Drinks, with the volume being added as the preselected serving.
    func templateToSave() -> DrinkTemplate? {
        guard var template = snapshot() else { return nil }
        guard let ml = volumeMl, ml > 0 else { return template }
        if let index = template.servings.firstIndex(where: { abs($0.ml - ml) < 0.5 }) {
            template.servings.insert(template.servings.remove(at: index), at: 0)
        } else {
            template.servings.removeAll { $0.label == Self.ownServingLabel }
            template.servings.insert(Serving(label: Self.ownServingLabel, ml: ml), at: 0)
        }
        return template
    }

    /// One line, e.g. "Grande Oat Latte · 190 kcal · 150 mg caffeine".
    func summary(_ settings: SettingsManager) -> String {
        // "My serving" says nothing about how much, so the volume is shown instead.
        let named = servingLabel == Self.ownServingLabel ? nil : servingLabel
        let amount = named ?? volumeMl.map { settings.formatVolumeWithUnit($0) }
        var parts = [[amount, name].compactMap { $0 }.joined(separator: " ")]
        if let kcal = Self.parse(calories) { parts.append("\(String(format: "%.0f", kcal)) kcal") }
        if let mg = Drink.parseCaffeine(caffeine).mg {
            parts.append("\(String(format: "%.0f", mg)) mg caffeine")
        }
        return parts.joined(separator: " · ")
    }
}

extension DrinkTemplate {
    /// A drink's own numbers per 100 ml, keeping the servings and category of `base`.
    /// The drink's volume must be above zero.
    static func per100ml(of drink: Drink, like base: DrinkTemplate?) -> DrinkTemplate {
        let ratio = 100 / drink.volume
        var template = base ?? DrinkTemplate(name: drink.name, nutritionPer100ml: .zero, category: "Other",
                                             servings: DrinkCategory.defaultServings("Other"), source: "Custom")
        template.name = drink.name
        template.nutritionPer100ml = NutritionInfo(carbohydrates: drink.carbohydrates * ratio,
                                                   protein: drink.protein * ratio,
                                                   calories: drink.calories * ratio)
        template.caffeineMgPer100ml = drink.caffeineMg.map { $0 * ratio }
        template.alcoholicOverride = drink.isAlcoholic
        template.userEdited = true
        return template
    }
}
