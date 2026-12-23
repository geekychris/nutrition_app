import Foundation

struct USDAFoodSearchResult: Codable {
    let foods: [USDAFood]
}

struct USDAFood: Codable, Identifiable {
    let fdcId: Int
    let description: String
    let foodNutrients: [USDANutrient]?
    
    var id: Int { fdcId }
    
    func toNutritionInfo() -> NutritionInfo {
        guard let nutrients = foodNutrients else {
            return NutritionInfo.zero
        }
        
        var carbs = 0.0
        var protein = 0.0
        var calories = 0.0
        
        for nutrient in nutrients {
            let name = nutrient.nutrientName.lowercased()
            let unit = nutrient.unitName?.lowercased() ?? ""
            
            // Match carbohydrates (nutrient ID 1005)
            if name.contains("carbohydrate") && carbs == 0 {
                carbs = nutrient.value ?? 0
            }
            
            // Match protein (nutrient ID 1003)
            if name.contains("protein") && protein == 0 {
                protein = nutrient.value ?? 0
            }
            
            // Match energy/calories (nutrient ID 1008)
            if (name.contains("energy") || name.contains("calorie")) && unit == "kcal" && calories == 0 {
                calories = nutrient.value ?? 0
            }
        }
        
        return NutritionInfo(carbohydrates: carbs, protein: protein, calories: calories)
    }
}

struct USDANutrient: Codable {
    let nutrientName: String
    let value: Double?
    let unitName: String?
}

enum NutritionAPIError: LocalizedError {
    case rateLimited
    
    var errorDescription: String? {
        "USDA rate limit reached. Add your own free API key in Settings, or try again later."
    }
}

class NutritionAPIService {
    static let shared = NutritionAPIService()
    /// How online drinks name their source.
    static let drinkSource = "USDA FoodData Central search"
    
    private let session: URLSession
    
    init(session: URLSession = .shared) {
        self.session = session
    }
    
    // USDA FoodData Central API - free, no API key required for basic search
    private let baseURL = "https://api.nal.usda.gov/fdc/v1"
    
    // Free personal keys: https://fdc.nal.usda.gov/api-key-signup.html
    // DEMO_KEY works without signup but is heavily rate-limited.
    private var apiKey: String {
        let key = SettingsManager.shared.usdaAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? "DEMO_KEY" : key
    }
    
    func searchFood(query: String) async throws -> [USDAFood] {
        let apiKey = self.apiKey
        
        guard !query.isEmpty else { return [] }
        
        // Removed dataType filter to get all food types (Branded, Survey, Foundation, etc.)
        var components = URLComponents(string: "\(baseURL)/foods/search")
        components?.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "pageSize", value: "20")
        ]
        // URLQueryItem leaves "+" unescaped, which the server would read as a space
        let encodedQuery = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        
        guard let url = components?.url else {
            throw URLError(.badURL)
        }
        
        let (data, response) = try await URLSession.shared.data(from: url)
        
        if (response as? HTTPURLResponse)?.statusCode == 429 {
            throw NutritionAPIError.rateLimited
        }
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        
        let result = try JSONDecoder().decode(USDAFoodSearchResult.self, from: data)
        return result.foods
    }
    
    /// Branded and survey (FNDDS) beverages, as per-100 ml templates.
    func searchDrinks(query: String) async throws -> [DrinkTemplate] {
        guard !query.isEmpty else { return [] }
        var components = URLComponents(string: "\(baseURL)/foods/search")
        components?.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "dataType", value: "Branded,Survey (FNDDS)"),
            URLQueryItem(name: "pageSize", value: "50")
        ]
        let encodedQuery = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        guard let url = components?.url else {
            throw URLError(.badURL)
        }
        
        let (data, response) = try await session.data(from: url)
        
        if (response as? HTTPURLResponse)?.statusCode == 429 {
            throw NutritionAPIError.rateLimited
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        
        var names = Set<String>()
        return try JSONDecoder().decode(USDADrinkSearchResult.self, from: data).foods
            .compactMap { $0.toTemplate() }
            .filter { names.insert($0.name.lowercased()).inserted }
    }
    
    /// What to show when an online drink search fails.
    static func message(for error: Error) -> String {
        if let apiError = error as? NutritionAPIError {
            return apiError.localizedDescription
        }
        guard let urlError = error as? URLError else {
            return "Unable to search. Please try again."
        }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "No internet connection. Built-in and saved drinks still work."
        case .timedOut:
            return "Request timed out. Please try again."
        default:
            return "Network error. Please check your connection."
        }
    }
    
    func getFoodDetails(fdcId: Int) async throws -> USDAFood {
        let urlString = "\(baseURL)/food/\(fdcId)?api_key=\(self.apiKey)"
        
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        
        let (data, response) = try await URLSession.shared.data(from: url)
        
        if (response as? HTTPURLResponse)?.statusCode == 429 {
            throw NutritionAPIError.rateLimited
        }
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        
        let food = try JSONDecoder().decode(USDAFood.self, from: data)
        return food
    }
}

// MARK: - Drink search

struct USDADrinkSearchResult: Decodable {
    let foods: [USDADrinkHit]
}

struct USDADrinkHit: Decodable {
    struct Nutrient: Decodable {
        let nutrientId: Int?
        let unitName: String?
        let value: Double?
    }
    struct Measure: Decodable {
        let disseminationText: String?
        let gramWeight: Double?
        let rank: Int?
    }

    let fdcId: Int
    let description: String
    let dataType: String?
    let foodNutrients: [Nutrient]?
    let foodCategory: String?
    let brandOwner: String?
    let brandName: String?
    let servingSize: Double?
    let servingSizeUnit: String?
    let foodMeasures: [Measure]?

    private static let nonBeverageWords: Set<String> = [
        "oil", "oils", "syrup", "syrups", "molasses", "sauce", "sauces", "dressing", "vinegar",
        "marinades", "dips", "soup", "soups", "gravy", "toppings", "ice"
    ]
    private static let beverageWords: Set<String> = [
        "drink", "drinks", "beverage", "beverages", "coffee", "tea", "juice", "juices", "milk", "water",
        "soda", "beer", "wine", "liquor", "cocktail", "cocktails", "smoothie", "smoothies", "shake",
        "shakes", "kombucha"
    ]

    private var categoryWords: Set<String> {
        Set((foodCategory ?? "").lowercased().split { !$0.isLetter }.map(String.init))
    }

    private var isBeverage: Bool {
        // Oils, syrups and sauces are measured in ml too, but are not drinks.
        if let unit = servingSizeUnit?.lowercased(), unit == "ml" || unit == "mlt" {
            return categoryWords.isDisjoint(with: Self.nonBeverageWords)
        }
        // A branded product measured by weight is a mix or a food, whatever its category says.
        if dataType == "Branded" { return false }
        return !categoryWords.isDisjoint(with: Self.beverageWords)
    }

    private func amount(_ id: Int) -> Double? {
        foodNutrients?.first { $0.nutrientId == id }?.value
    }

    /// nil for a hit that is not a drink or has no energy value.
    /// Weights are taken as volumes (1 g = 1 ml); a missing caffeine or alcohol value stays unknown.
    func toTemplate() -> DrinkTemplate? {
        let energy = foodNutrients?.first { $0.nutrientId == 1008 && $0.unitName?.lowercased() == "kcal" }?.value
        guard isBeverage, let calories = energy else { return nil }

        let alcohol = amount(1018).map { ($0 / 0.789 * 10).rounded() / 10 }
        let alcoholic = (alcohol ?? 0) > 0.5 || !categoryWords.isDisjoint(with: ["beer", "wine", "liquor"])

        var name = description.capitalized
        if let brand = brandName ?? brandOwner, !brand.isEmpty {
            name += " (\(brand.capitalized))"
        }

        let category: String
        if categoryWords.contains("coffee") { category = "Coffee" }
        else if categoryWords.contains("tea") { category = "Tea" }
        else if categoryWords.contains("beer") { category = "Beer" }
        else if categoryWords.contains("wine") { category = "Wine" }
        else { category = "Other" }

        var servings: [Serving] = []
        let unit = servingSizeUnit?.lowercased() ?? ""
        if let size = servingSize, size > 0, ["ml", "mlt", "g", "grm"].contains(unit) {
            servings.append(Serving(label: "Serving", ml: size))
        }
        for measure in (foodMeasures ?? []).sorted(by: { ($0.rank ?? 0) < ($1.rank ?? 0) }) {
            // FNDDS ranks "1 fl oz" first for most drinks. It is a unit, not a serving, and the
            // first serving is the one preselected.
            guard let label = measure.disseminationText, label != "Quantity not specified",
                  !label.hasPrefix("1 fl oz"),
                  let grams = measure.gramWeight, grams > 0 else { continue }
            servings.append(Serving(label: label, ml: grams))
        }
        servings += DrinkCategory.defaultServings(category)
        var labels = Set<String>()
        servings = servings.filter { labels.insert($0.label).inserted }

        return DrinkTemplate(
            name: name,
            nutritionPer100ml: NutritionInfo(carbohydrates: amount(1005) ?? 0,
                                             protein: amount(1003) ?? 0,
                                             calories: calories),
            category: category,
            sugarPer100ml: amount(2000),
            fatPer100ml: amount(1004),
            alcoholPercent: alcohol,
            caffeineMgPer100ml: amount(1057),
            servings: servings,
            source: "\(NutritionAPIService.drinkSource), FDC \(fdcId)",
            alcoholicOverride: alcoholic)
    }
}
