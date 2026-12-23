import SwiftData
import XCTest

private final class Marker {}
private let testBundle = Bundle(for: Marker.self)
private let database = NutritionDatabase()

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

    /// The first serving is preselected, so it must be one a person would actually drink.
    func testPreselectedServingIsPlausible() throws {
        for drink in database.drinks {
            let serving = try XCTUnwrap(drink.servings.first, drink.name)
            XCTAssertLessThanOrEqual(drink.caffeineMg(forVolumeMl: serving.ml) ?? 0, 300, drink.name)
        }
        for name in ["Doppio", "Decaf Espresso", "Macchiato", "Cuban Coffee"] {
            XCTAssertLessThanOrEqual(try XCTUnwrap(bundled(name).servings.first).ml, 75, name)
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
        XCTAssertEqual(try XCTUnwrap(bundled("Vodka").alcoholPercent), 40.1, accuracy: 0.5)
        XCTAssertTrue(try bundled("Beer (Regular)").isAlcoholic)
        XCTAssertFalse(try bundled("Latte").isAlcoholic)
    }
}

final class DrinkSearchTests: XCTestCase {
    private func first(_ query: String) -> String? {
        database.searchDrinks(query).first?.name
    }

    func testPlural() {
        XCTAssertEqual(first("lattes"), "Latte")
        XCTAssertEqual(first("oat lattes"), "Oat Latte")
    }

    func testPartialAndSynonym() throws {
        XCTAssertEqual(first("coke"), "Coca-Cola")
        XCTAssertEqual(first("cocacola"), "Coca-Cola")
        XCTAssertEqual(first("coca-col"), "Coca-Cola")
        XCTAssertEqual(first("flat wh"), "Flat White")
        XCTAssertEqual(first("IPA"), "IPA")
        XCTAssertEqual(first("oat latte"), "Oat Latte")
        XCTAssertEqual(first("gin"), "Gin")
        XCTAssertEqual(first("coca cola"), "Coca-Cola")
        XCTAssertEqual(first("coca"), "Coca-Cola")
        // A brand must not lead only to its diet version.
        XCTAssertEqual(first("pepsi"), "Pepsi")
        XCTAssertEqual(first("diet pepsi"), "Diet Cola")
        for brand in ["coors", "miller"] {
            XCTAssertTrue(database.searchDrinks(brand).map(\.name).contains("Beer (Regular)"), brand)
        }
        XCTAssertEqual(first("short latte"), "Latte")
        XCTAssertTrue(database.searchDrinks("starbucks").map(\.name).contains("Latte"))
        XCTAssertTrue(database.searchDrinks("zzzz-no-such-drink").isEmpty)
        XCTAssertTrue(database.searchDrinks("!!").isEmpty)
        XCTAssertEqual(database.searchDrinks("").count, database.drinks.count)
        let mine = DrinkTemplate(name: "My Smoothie Zed", nutritionPer100ml: .zero, category: "Smoothie")
        XCTAssertEqual(database.searchDrinks("zed", extra: [mine]).map(\.name), ["My Smoothie Zed"])
    }
}

final class DrinkDraftTests: XCTestCase {
    func testSavedCustomDrinkKeepsItsVolumeAsFirstServing() throws {
        var custom = DrinkDraft(customNamed: "House Brew", time: Date())
        custom.setVolumeText("320", unit: .metric)
        custom.set(.calories, "64")
        let saved = try XCTUnwrap(custom.templateToSave())
        XCTAssertEqual(saved.servings.first, Serving(label: "My serving", ml: 320))
        XCTAssertEqual(DrinkDraft(template: saved, time: Date()).volumeMl, 320)

        custom.setVolumeText("240", unit: .metric)
        let cup = try XCTUnwrap(custom.templateToSave())
        XCTAssertEqual(cup.servings.first, Serving(label: "Cup", ml: 240))
        XCTAssertEqual(cup.servings.count, 1)
    }

    func testCoffeeAndTeaOfferShortAndVenti() {
        for category in ["Coffee", "Tea"] {
            let labels = DrinkCategory.defaultServings(category).map(\.label)
            XCTAssertEqual(labels.first, "Cup")
            XCTAssertTrue(labels.contains("Short") && labels.contains("Venti"), category)
        }
    }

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
        XCTAssertTrue(water.summary(settings).hasSuffix("· 0 mg caffeine"))
        let shake = DrinkDraft(template: try bundled("Protein Shake"), time: noon)
        XCTAssertFalse(shake.summary(settings).contains("caffeine"))
    }

    func testEditedValueIsSavedAndAServingChangeRecomputes() throws {
        let cola = try bundled("Coca-Cola")
        let can = Serving(label: "Can", ml: 355), bottle = Serving(label: "Bottle", ml: 500)
        var draft = DrinkDraft(template: cola, time: noon)
        draft.select(can)
        draft.set(.calories, "71")
        XCTAssertEqual(draft.makeDrink()?.calories, 71)
        XCTAssertEqual(try XCTUnwrap(draft.snapshot()).nutritionPer100ml.calories, 20, accuracy: 1e-9)
        draft.select(bottle)
        XCTAssertEqual(draft.calories, String(format: "%.0f", cola.nutritionPer100ml.calories * 5))
        XCTAssertEqual(draft.snapshot(), cola)
        draft.set(.carbs, "1,5")
        XCTAssertEqual(draft.makeDrink()?.carbohydrates, 1.5)
    }

    func testCustomDrink() {
        var custom = DrinkDraft(customNamed: "Brew", time: noon)
        XCTAssertFalse(custom.isValid)
        custom.setVolumeText("250", unit: .metric)
        XCTAssertFalse(custom.isValid, "calories are required")
        custom.set(.calories, "12,5")
        XCTAssertEqual(custom.makeDrink()?.calories, 12.5)
        XCTAssertEqual(custom.makeDrink()?.carbohydrates, 0)
        XCTAssertEqual(custom.makeDrink()?.protein, 0)
        XCTAssertNil(custom.makeDrink()?.caffeineMg)
        custom.select(Serving(label: "Bottle", ml: 500))
        XCTAssertEqual(custom.calories, "12,5", "a custom drink has nothing to recompute from")
        custom.set(.caffeine, "-1")
        XCTAssertFalse(custom.isValid)
        custom.set(.caffeine, "")
        custom.set(.protein, "x")
        XCTAssertFalse(custom.isValid)
        custom.set(.protein, "")
        custom.setVolumeText("12", unit: .imperial)
        XCTAssertEqual(custom.makeDrink()?.volume ?? 0, 354.9, accuracy: 0.1)
    }

    func testImperialSummaryShowsFluidOunces() throws {
        settings.measurementUnit = .imperial
        var draft = DrinkDraft(template: try bundled("Latte"), time: noon)
        draft.setVolumeText("12", unit: .imperial)
        XCTAssertTrue(draft.summary(settings).hasPrefix("12.0 fl oz Latte · "), draft.summary(settings))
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

final class RecentDrinksTests: XCTestCase {
    private func added(_ name: String, ml: Double, minute: Double) throws -> Drink {
        let draft = DrinkDraft(template: try bundled(name), volumeMl: ml, time: noon.addingTimeInterval(minute * 60))
        return try XCTUnwrap(draft.makeDrink())
    }

    func testNewestFirstOnePerNameWithLastServing() throws {
        let records = [try added("Latte", ml: 355, minute: 0), try added("Water", ml: 240, minute: 1),
                       try added("Latte", ml: 473, minute: 2)]
        let recents = RecentDrinks.from(records: records, catalog: database.drinks)
        XCTAssertEqual(recents.map(\.template.name), ["Latte", "Water"])
        XCTAssertEqual(recents[0].volumeMl, 473)
        XCTAssertEqual(recents[0].servingLabel, "Grande")
        // Untouched values resolve to the catalog entry, without rounding drift.
        XCTAssertEqual(recents[0].template, try bundled("Latte"))
        XCTAssertEqual(RecentDrinks.from(records: records, catalog: database.drinks, limit: 1).count, 1)
    }

    func testEditedAndUnknownDrinksKeepTheirNumbers() throws {
        let latte = try added("Latte", ml: 500, minute: 0)
        latte.calories = 250
        latte.caffeineMg = 100
        let own = Drink(name: "Grandma's Nog", volume: 200,
                        nutrition: NutritionInfo(carbohydrates: 20, protein: 8, calories: 300),
                        isAlcoholic: true, timestamp: noon)
        let empty = Drink(name: "Nothing", volume: 0, nutrition: .zero, isAlcoholic: false, timestamp: noon)
        let recents = RecentDrinks.from(records: [latte, own, empty], catalog: database.drinks)
        XCTAssertEqual(Set(recents.map(\.template.name)), ["Latte", "Grandma's Nog"])
        let usual = try XCTUnwrap(recents.first { $0.template.name == "Latte" })
        XCTAssertEqual(usual.template.nutritionPer100ml.calories, 50)
        XCTAssertEqual(usual.template.caffeineMgPer100ml, 20)
        XCTAssertEqual(usual.template.servings, try bundled("Latte").servings)
        let nog = try XCTUnwrap(recents.first { $0.template.name == "Grandma's Nog" })
        let again = try XCTUnwrap(DrinkDraft(template: nog.template, volumeMl: nog.volumeMl, time: noon).makeDrink())
        XCTAssertEqual(again.calories, 300)
        XCTAssertTrue(again.isAlcoholic)
        XCTAssertNil(again.caffeineMg)
    }

    func testRecentsSurviveReopeningTheStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() throws -> ModelContainer {
            let configuration = ModelConfiguration(url: directory.appendingPathComponent("meals.store"),
                                                   cloudKitDatabase: .none)
            return try ModelContainer(for: Meal.self, Drink.self, FoodItem.self, configurations: configuration)
        }
        do {
            let context = ModelContext(try open())
            context.insert(try added("Latte", ml: 473, minute: 0))
            try context.save()
        }
        let records = try ModelContext(try open()).fetch(RecentDrinks.descriptor)
        XCTAssertEqual(RecentDrinks.from(records: records, catalog: database.drinks).map(\.volumeMl), [473])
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

    func testFavoritesAndSavedPersist() throws {
        let catalog = database.drinks
        let library = DrinkLibrary(defaults: defaults)
        let latte = try bundled("Latte")
        library.toggleFavorite(latte, volumeMl: 355, servingLabel: "Tall")
        library.recordUse("latte", volumeMl: 473, servingLabel: "Grande")
        library.recordUse("Water", volumeMl: 240, servingLabel: "Glass")
        let saved = library.save(latte, catalog: catalog)
        XCTAssertEqual(saved.name, "Latte (saved)")

        let reloaded = DrinkLibrary(defaults: defaults)
        XCTAssertEqual(reloaded.favorites.map(\.template.name), ["Latte"])
        XCTAssertEqual(reloaded.favorites.first?.volumeMl, 473)
        XCTAssertEqual(reloaded.favorites.first?.servingLabel, "Grande")
        XCTAssertEqual(reloaded.saved.map(\.name), ["Latte (saved)"])
        reloaded.save(saved, catalog: catalog)
        XCTAssertEqual(reloaded.saved.count, 1)
        reloaded.deleteSaved("Latte (saved)")
        reloaded.toggleFavorite(latte)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).saved.isEmpty)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).favorites.isEmpty)
    }

    private func editedLatte() throws -> DrinkDraft {
        var draft = DrinkDraft(template: try bundled("Latte"), time: Date())
        draft.set(.calories, "300")
        draft.set(.caffeine, "200")
        return draft
    }

    /// The numbers the favorite's row shows and its + button adds, after a restart.
    private func favoriteNumbers() throws -> [Double?] {
        let library = DrinkLibrary(defaults: defaults)
        let favorite = try XCTUnwrap(library.favorites.first)
        let drink = try XCTUnwrap(DrinkDraft(template: library.current(favorite.template, catalog: database.drinks),
                                             volumeMl: favorite.volumeMl, servingLabel: favorite.servingLabel,
                                             time: Date()).makeDrink())
        return [drink.calories, drink.caffeineMg]
    }

    func testFavoriteKeepsEditedNumbers() throws {
        let draft = try editedLatte()
        DrinkLibrary(defaults: defaults).toggleFavorite(try XCTUnwrap(draft.snapshot()),
                                                        volumeMl: draft.volumeMl,
                                                        servingLabel: draft.servingLabel)
        XCTAssertEqual(try favoriteNumbers(), [300, 200])
    }

    func testFavoriteFollowsWhatWasLastAdded() throws {
        let library = DrinkLibrary(defaults: defaults)
        let latte = try bundled("Latte")
        let plain = DrinkDraft(template: latte, time: Date())
        library.toggleFavorite(latte, volumeMl: plain.volumeMl, servingLabel: plain.servingLabel)

        let edited = try editedLatte()
        library.recordUse("Latte", volumeMl: try XCTUnwrap(edited.volumeMl),
                          servingLabel: edited.servingLabel, template: edited.snapshot())
        XCTAssertEqual(try favoriteNumbers(), [300, 200])

        library.recordUse("Latte", volumeMl: try XCTUnwrap(plain.volumeMl),
                          servingLabel: plain.servingLabel, template: plain.snapshot())
        XCTAssertEqual(try favoriteNumbers(), [plain.makeDrink()?.calories, plain.makeDrink()?.caffeineMg])
    }

    func testCorruptDataIsAnEmptyLibrary() {
        defaults.set(Data("not json".utf8), forKey: DrinkLibrary.favoritesKey)
        defaults.set(Data("not json".utf8), forKey: DrinkLibrary.savedKey)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).favorites.isEmpty)
        XCTAssertTrue(DrinkLibrary(defaults: defaults).saved.isEmpty)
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
        XCTAssertFalse(latte.servings.contains { $0.label.hasPrefix("1 fl oz") })
        // What the detail screen preselects and Save would record.
        for drink in drinks {
            let draft = DrinkDraft(template: drink, time: Date())
            XCTAssertEqual(draft.servingLabel, "1 cup (8 fl oz)", drink.name)
            XCTAssertEqual(draft.volumeMl, 240, drink.name)
        }
        XCTAssertEqual(DrinkDraft(template: latte, time: Date()).makeDrink()?.calories, 65)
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

    /// Some survey drinks list nothing but fluid ounces.
    func testFluidOunceOnlyResultUsesCategoryServing() async throws {
        StubProtocol.handler = { _ in (200, Data("""
            {"foods": [{"fdcId": 1, "description": "Example iced tea", "foodCategory": "Tea",
              "foodNutrients": [{"nutrientId": 1008, "unitName": "KCAL", "value": 30}],
              "foodMeasures": [{"disseminationText": "1 fl oz (no ice)", "gramWeight": 30, "rank": 1},
                               {"disseminationText": "1 fl oz (with ice)", "gramWeight": 23, "rank": 2}]}]}
            """.utf8)) }
        let results = try await service.searchDrinks(query: "tea")
        let drink = try XCTUnwrap(results.first)
        XCTAssertEqual(drink.servings.first, Serving(label: "Cup", ml: 240))
        XCTAssertFalse(drink.servings.contains { $0.label.hasPrefix("1 fl oz") })
    }

    func testOfflineAndRateLimit() async {
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await service.searchDrinks(query: "cola")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(NutritionAPIService.message(for: error),
                           "No internet connection. Built-in and saved drinks still work.")
        }
        StubProtocol.handler = { _ in (429, Data()) }
        do {
            _ = try await service.searchDrinks(query: "cola")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(NutritionAPIService.message(for: error), NutritionAPIError.rateLimited.errorDescription)
        }
        StubProtocol.handler = { _ in (500, Data()) }
        do {
            _ = try await service.searchDrinks(query: "cola")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(NutritionAPIService.message(for: error), "Network error. Please check your connection.")
        }
    }
}
