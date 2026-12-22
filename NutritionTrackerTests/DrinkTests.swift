import XCTest

private final class Marker {}
private let testBundle = Bundle(for: Marker.self)
private let database = NutritionDatabase(bundle: testBundle)

private func bundled(_ name: String) throws -> DrinkTemplate {
    try XCTUnwrap(database.drinks.first { $0.name == name }, name)
}

private let header = "name,category,synonyms,calories,carbs,sugar,protein,fat,caffeine,alcohol,servings,source"
private let noon = Date(timeIntervalSince1970: 1_800_000_000)

final class DrinkCatalogTests: XCTestCase {
    func testBundledFileParses() throws {
        let url = try XCTUnwrap(testBundle.url(forResource: "DRINKS", withExtension: "csv"))
        let (drinks, errors) = DrinkCatalog.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(errors, [])
        XCTAssertGreaterThanOrEqual(drinks.count, 300)
        XCTAssertEqual(Set(drinks.map { $0.name.lowercased() }).count, drinks.count)
        for drink in drinks {
            XCTAssertGreaterThanOrEqual(drink.nutritionPer100ml.calories, 0, drink.name)
            XCTAssertTrue(DrinkCategory.all.contains(drink.category), drink.name)
            XCTAssertFalse(drink.source.isEmpty, drink.name)
            XCTAssertTrue(drink.servings.first.map { $0.ml > 0 } ?? false, drink.name)
            XCTAssertLessThanOrEqual(drink.alcoholPercent ?? 0, 80, drink.name)
        }
    }

    func testParserRejectsBadRows() {
        let csv = [header,
                   "Good,Coffee,\"a|b, c\",1,0,,0,,,,,x",
                   "good,Coffee,,1,0,,0,,,,,x",
                   "No Calories,Coffee,,,0,,0,,,,,x",
                   "No Category,,,1,0,,0,,,,,x",
                   "Bad Serving,Tea,,1,0,,0,,,,Cup,x",
                   "Zero,Tea,,1,0,,0,,0,,Cup=100,x"].joined(separator: "\r\n")
        let (drinks, errors) = DrinkCatalog.parse(csv)
        XCTAssertEqual(drinks.map(\.name), ["Good", "Zero"])
        XCTAssertEqual(errors.count, 4)
        XCTAssertEqual(drinks[0].synonyms, ["a", "b, c"])
        XCTAssertNil(drinks[0].caffeineMgPer100ml)
        XCTAssertEqual(drinks[1].caffeineMgPer100ml, 0)
        XCTAssertEqual(drinks[1].servings, [Serving(label: "Cup", ml: 100)])
    }

    func testCoverage() throws {
        for category in DrinkCategory.all {
            XCTAssertTrue(database.drinks.contains { $0.category == category }, category)
        }
        for name in ["Latte", "Skim Latte", "Oat Latte", "Almond Latte", "Cappuccino", "Flat White", "Mocha",
                     "Cold Brew", "Espresso", "Matcha Latte", "Chai Latte", "Red Bull", "Monster", "Celsius",
                     "Kombucha", "Hard Seltzer", "IPA", "Stout", "Coffee (Black)", "Tea (Unsweetened)",
                     "Water", "Coca-Cola", "Beer (Regular)", "Wine (Red)"] {
            _ = try bundled(name)
        }
        // Alcohol is % ABV, not the grams FDC reports.
        XCTAssertEqual(try XCTUnwrap(bundled("Vodka").alcoholPercent), 42.3, accuracy: 0.5)
        XCTAssertTrue(try bundled("Beer (Regular)").isAlcoholic)
        XCTAssertFalse(try bundled("Latte").isAlcoholic)
    }
}

final class DrinkSearchTests: XCTestCase {
    private func first(_ query: String) -> String? {
        database.searchDrinks(query).first?.name
    }

    func testPartialAndSynonym() throws {
        XCTAssertEqual(first("coke"), "Coca-Cola")
        XCTAssertEqual(first("cocacola"), "Coca-Cola")
        XCTAssertEqual(first("coca-col"), "Coca-Cola")
        XCTAssertEqual(first("flat wh"), "Flat White")
        XCTAssertEqual(first("IPA"), "IPA")
        XCTAssertEqual(first("oat latte"), "Oat Latte")
        XCTAssertEqual(first("gin"), "Gin")
        XCTAssertTrue(database.searchDrinks("zzzz-no-such-drink").isEmpty)
        XCTAssertTrue(database.searchDrinks("!!").isEmpty)
        XCTAssertEqual(database.searchDrinks("").count, database.drinks.count)
        let mine = DrinkTemplate(name: "My Smoothie Zed", nutritionPer100ml: .zero, category: "Smoothie")
        XCTAssertEqual(database.searchDrinks("zed", extra: [mine]).map(\.name), ["My Smoothie Zed"])
    }
}

final class DrinkDraftTests: XCTestCase {
    private let settings = SettingsManager.shared
    private var unit = MeasurementUnit.metric

    override func setUp() {
        unit = settings.measurementUnit
        settings.measurementUnit = .metric
    }

    override func tearDown() {
        settings.measurementUnit = unit
    }

    func testServingScalingAndSummary() throws {
        let latte = try bundled("Oat Latte")
        var draft = DrinkDraft(template: latte, time: noon)
        XCTAssertEqual(draft.servingLabel, "Tall")
        draft.select(try XCTUnwrap(latte.servings.first { $0.label == "Grande" }))
        let kcal = String(format: "%.0f", latte.nutritionPer100ml.calories * 4.73)
        let mg = String(format: "%.0f", try XCTUnwrap(latte.caffeineMgPer100ml) * 4.73)
        XCTAssertEqual(draft.calories, kcal)
        XCTAssertEqual(draft.summary(settings), "Grande Oat Latte · \(kcal) kcal · \(mg) mg caffeine")

        draft.setVolumeText("200", unit: .metric)
        XCTAssertNil(draft.servingLabel)
        XCTAssertTrue(draft.summary(settings).hasPrefix("200 ml Oat Latte · "))
        draft.setVolumeText("10", unit: .imperial)
        XCTAssertEqual(try XCTUnwrap(draft.volumeMl), 295.7, accuracy: 0.1)

        let water = DrinkDraft(template: try bundled("Water"), time: noon)
        XCTAssertFalse(water.summary(settings).contains("caffeine"))
        let shake = DrinkDraft(template: try bundled("Protein Shake"), time: noon)
        XCTAssertTrue(shake.summary(settings).hasSuffix("caffeine unknown"))
    }

    func testEditsSurviveServingChange() throws {
        let cola = try bundled("Coca-Cola")
        let can = Serving(label: "Can", ml: 355), bottle = Serving(label: "Bottle", ml: 500)
        var draft = DrinkDraft(template: cola, time: noon)
        draft.select(can)
        XCTAssertFalse(draft.edited)
        let carbsAtBottle = String(format: "%.1f", cola.nutritionPer100ml.carbohydrates * 5)
        draft.set(.calories, "71")
        XCTAssertTrue(draft.edited)
        draft.select(bottle)
        XCTAssertEqual(draft.calories, "100")
        XCTAssertEqual(draft.carbs, carbsAtBottle)
        for _ in 0..<5 {
            draft.select(can)
            draft.select(bottle)
        }
        XCTAssertEqual(draft.calories, "100")
        draft.set(.carbs, "1,5")
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.makeDrink()?.carbohydrates, 1.5)
        draft.set(.carbs, "")
        XCTAssertFalse(draft.isValid)

        var custom = DrinkDraft(customNamed: "Brew", time: noon)
        XCTAssertFalse(custom.isValid)
        custom.setVolumeText("250", unit: .metric)
        custom.set(.carbs, "10")
        custom.set(.protein, "1")
        custom.set(.calories, "50")
        custom.select(bottle)
        XCTAssertEqual(custom.calories, "50")
        XCTAssertTrue(custom.isValid)
        custom.set(.calories, "abc")
        XCTAssertFalse(custom.isValid)
    }

    func testMakeDrinkKeepsTimeAndCaffeine() throws {
        let espresso = try bundled("Espresso")
        let drink = try XCTUnwrap(DrinkDraft(template: espresso, time: noon).makeDrink())
        XCTAssertEqual(drink.name, "Espresso")
        XCTAssertEqual(drink.volume, 30)
        XCTAssertEqual(drink.caffeineMg, 63)
        XCTAssertEqual(drink.timestamp, noon)
        XCTAssertFalse(drink.isAlcoholic)
        XCTAssertNil(DrinkDraft(template: try bundled("Protein Shake"), time: noon).makeDrink()?.caffeineMg)

        var link = DrinkTimeLink()
        link.track([drink], mealTime: noon)
        let later = noon.addingTimeInterval(3600)
        XCTAssertEqual(link.time(of: drink, mealTime: later), later)
    }
}

final class DrinkLibraryTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "DrinkLibraryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testRecentsFavoritesSavedPersist() throws {
        let catalog = database.drinks
        let library = DrinkLibrary(defaults: defaults)
        let latte = try bundled("Latte")
        library.record(DrinkDraft(template: latte, time: noon))
        library.record(DrinkDraft(template: try bundled("Water"), time: noon))
        library.record(DrinkDraft(template: latte, volumeMl: 473, servingLabel: "Grande", time: noon))
        library.toggleFavorite(latte)
        let saved = library.save(latte, catalog: catalog)
        XCTAssertEqual(saved.name, "Latte (saved)")

        let reloaded = DrinkLibrary(defaults: defaults)
        XCTAssertEqual(reloaded.recents.map(\.template.name), ["Latte", "Water"])
        XCTAssertEqual(reloaded.recents.first?.servingLabel, "Grande")
        XCTAssertEqual(reloaded.recents.first?.volumeMl, 473)
        XCTAssertTrue(reloaded.isFavorite("Latte"))
        XCTAssertEqual(reloaded.saved.map(\.name), ["Latte (saved)"])
        reloaded.save(saved, catalog: catalog)
        XCTAssertEqual(reloaded.saved.count, 1)
        reloaded.deleteSaved("Latte (saved)")
        reloaded.toggleFavorite(latte)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).saved.isEmpty)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).favorites.isEmpty)

        for i in 0..<25 {
            var drink = latte
            drink.name = "Drink \(i)"
            library.record(DrinkDraft(template: drink, time: noon))
        }
        XCTAssertEqual(library.recents.count, 20)
        XCTAssertEqual(library.recents.first?.template.name, "Drink 24")
    }

    func testEditedRecentKeepsItsNumbers() throws {
        let library = DrinkLibrary(defaults: defaults)
        var fixed = try bundled("Latte")
        fixed.nutritionPer100ml.calories = 99

        library.record(DrinkDraft(template: try bundled("Latte"), time: noon))
        XCTAssertEqual(library.resolve(library.recents[0], catalog: [fixed]).nutritionPer100ml.calories, 99)

        var edited = DrinkDraft(template: try bundled("Latte"), time: noon)
        edited.set(.calories, "200")
        library.record(edited)
        XCTAssertNotEqual(library.resolve(library.recents[0], catalog: [fixed]).nutritionPer100ml.calories, 99)
    }

    func testCorruptDataIsAnEmptyLibrary() {
        defaults.set(Data("not json".utf8), forKey: DrinkLibrary.key)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).recents.isEmpty)
    }
}

private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let (status, data) = try XCTUnwrap(Self.handler)(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

final class DrinkOnlineSearchTests: XCTestCase {
    private var service: NutritionAPIService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return NutritionAPIService(session: URLSession(configuration: configuration))
    }

    override func tearDown() {
        StubProtocol.handler = nil
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(testBundle.url(forResource: name, withExtension: "json"), name))
    }

    func testFixtureResultsParse() async throws {
        let survey = try fixture("usda-survey-latte")
        var requested: URL?
        StubProtocol.handler = { request in
            requested = request.url
            return (200, survey)
        }
        let drinks = try await service.searchDrinks(query: "iced latte")
        let items = URLComponents(url: try XCTUnwrap(requested), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "dataType" }?.value, "Branded,Survey (FNDDS)")

        let latte = try XCTUnwrap(drinks.first { $0.name == "Coffee, Iced Latte" })
        XCTAssertEqual(latte.nutritionPer100ml, NutritionInfo(carbohydrates: 2.81, protein: 1.75, calories: 27))
        XCTAssertEqual(latte.sugarPer100ml, 2.51)
        XCTAssertEqual(latte.fatPer100ml, 1.01)
        XCTAssertEqual(latte.caffeineMgPer100ml, 37)
        XCTAssertEqual(latte.alcoholPercent, 0)
        XCTAssertFalse(latte.isAlcoholic)
        XCTAssertEqual(latte.servings.first, Serving(label: "1 fl oz", ml: 30))
        XCTAssertFalse(latte.servings.contains { $0.label == "Quantity not specified" })

        let branded = try fixture("usda-branded-drinks")
        StubProtocol.handler = { _ in (200, branded) }
        let hits = try await service.searchDrinks(query: "example")
        XCTAssertEqual(hits.map(\.name), ["Example Cold Brew (Example Co)"])
        XCTAssertNil(hits[0].caffeineMgPer100ml)
        XCTAssertNil(hits[0].alcoholPercent)
        XCTAssertEqual(hits[0].servings.first, Serving(label: "Serving", ml: 325))

        let suite = "DrinkOnlineSearchTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DrinkLibrary(defaults: defaults)
        library.save(hits[0], catalog: database.drinks)
        XCTAssertEqual(database.searchDrinks("example cold", extra: library.saved).first?.name, hits[0].name)
    }

    func testOfflineAndRateLimit() async {
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await service.searchDrinks(query: "cola")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(NutritionAPIService.message(for: error),
                           "No internet connection. Drinks in the app list still work offline.")
        }
        StubProtocol.handler = { _ in (429, Data()) }
        do {
            _ = try await service.searchDrinks(query: "cola")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(NutritionAPIService.message(for: error), NutritionAPIError.rateLimited.errorDescription)
        }
    }
}
