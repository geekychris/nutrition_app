import XCTest
import SwiftData

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
}

/// "slept badly, walked 30 minutes, coke at 4", as a model would report it.
private let example = [
    ParsedItem(kind: .sleep, text: "slept badly", quality: 2),
    ParsedItem(kind: .activity, text: "walked 30 minutes", activity: "walk", minutes: 30),
    ParsedItem(kind: .drink, text: "coke at 4", drinkName: "coke", hour: 4)
]

private func drink(_ name: String, hour: Int? = nil, meridiem: Meridiem? = nil, ml: Int? = nil,
                   quantity: Int? = nil) -> ParsedItem {
    ParsedItem(kind: .drink, text: name, drinkName: name, quantity: quantity, volumeMl: ml,
               hour: hour, meridiem: meridiem)
}

final class QuickEntryMapperTests: XCTestCase {
    private func map(_ items: [ParsedItem], day: Int = 10, now: Date = date(10, 18),
                     sleep: [SleepEntry] = [], sunlight: [SunlightEntry] = [],
                     disabled: Set<WellbeingKind> = []) -> (drafts: [QuickEntryDraft], notAdded: [String]) {
        QuickEntryMapper.map(items, in: QuickEntryContext(
            day: date(day), now: now, calendar: utc, sleep: sleep, sunlight: sunlight,
            disabled: disabled, locale: Locale(identifier: "en_US")))
    }

    private func time(of item: ParsedItem, day: Int = 10, now: Date = date(10, 18)) -> Date? {
        guard case let .drink(_, _, _, time)? = map([item], day: day, now: now).drafts.first?.payload
        else { return nil }
        return time
    }

    func testExampleSentenceMapsKindsAndTimes() throws {
        let result = map(example)
        XCTAssertEqual(result.notAdded, [])
        XCTAssertEqual(result.drafts.map(\.title), ["Sleep", "Walk", "Coca-Cola"])
        XCTAssertEqual(result.drafts.map(\.problem), [nil, nil, nil])
        XCTAssertEqual(result.drafts[0].payload,
                       .sleep(start: date(9, 23), end: date(10, 7), quality: 2, typedTimes: false))
        XCTAssertEqual(result.drafts[1].payload,
                       .activity(kind: .walk, minutes: 30, start: date(10, 17, 30), typedStart: false))
        guard case let .drink(template, quantity, volume, time) = result.drafts[2].payload else {
            return XCTFail("not a drink")
        }
        XCTAssertEqual(template.name, "Coca-Cola")
        XCTAssertEqual(quantity, 1)
        XCTAssertEqual(volume, 330)
        XCTAssertEqual(time, date(10, 16))
        XCTAssertTrue(result.drafts[2].assumed)
        XCTAssertTrue(result.drafts[2].detail.contains("330 ml (assumed)"))
    }

    func testHourResolution() throws {
        XCTAssertEqual(time(of: drink("coke", hour: 4)), date(10, 16))
        XCTAssertEqual(time(of: drink("coke", hour: 8)), date(10, 8))
        XCTAssertEqual(time(of: drink("coke", hour: 12)), date(10, 12))
        XCTAssertEqual(time(of: drink("coke", hour: 8, meridiem: .pm), now: date(10, 22)), date(10, 20))
        XCTAssertEqual(time(of: drink("coke", hour: 4, meridiem: .am)), date(10, 4))
        XCTAssertEqual(time(of: drink("coke", hour: 15)), date(10, 15))
        // 4 pm has not happened yet, 4 am has
        XCTAssertEqual(time(of: drink("coke", hour: 4), now: date(10, 9)), date(10, 4))
        let future = map([drink("coke", hour: 8, meridiem: .pm)]).drafts.first
        XCTAssertNotNil(future?.problem)
        XCTAssertEqual(time(of: drink("coke"), day: 9), date(9, 12))
        XCTAssertEqual(time(of: drink("coke")), date(10, 18))
    }

    func testTypedBedAndWakeTimes() {
        let typed = ParsedItem(kind: .sleep, bedHour: 11, wakeHour: 6, wakeMinute: 30)
        XCTAssertEqual(map([typed]).drafts.first?.payload,
                       .sleep(start: date(9, 23), end: date(10, 6, 30), quality: nil, typedTimes: true))
        let length = ParsedItem(kind: .sleep, minutes: 300)
        XCTAssertEqual(map([length]).drafts.first?.payload,
                       .sleep(start: date(10, 2), end: date(10, 7), quality: nil, typedTimes: true))
    }

    func testDrinkAliasesDefaultsAndUnknown() {
        let expected: [(String, String, Double, Bool)] = [
            ("coke", "Coca-Cola", 330, false), ("diet coke", "Diet Cola", 330, false),
            ("a cup of coffee", "Coffee (Black)", 240, false), ("red wine", "Wine (Red)", 150, true),
            ("white wine", "Wine (White)", 150, true), ("beers", "Beer (Regular)", 330, true),
            ("espresso", "Espresso", 30, false), ("whisky", "Whiskey", 44, true)
        ]
        for (typed, name, ml, alcoholic) in expected {
            guard case let .drink(template, _, volume, _)? = map([drink(typed)]).drafts.first?.payload else {
                XCTFail(typed)
                continue
            }
            XCTAssertEqual(template.name, name)
            XCTAssertEqual(volume, ml, typed)
            XCTAssertEqual(template.isAlcoholic, alcoholic, typed)
        }
        let coffee = QuickEntryMapper.template(named: "coffee", in: NutritionDatabase.shared.drinks)
        XCTAssertEqual(coffee?.caffeineMg(forVolumeMl: 240), 96)

        let typedVolume = map([drink("coke", ml: 500)]).drafts.first
        XCTAssertFalse(typedVolume?.assumed ?? true)
        XCTAssertTrue(typedVolume?.detail.hasPrefix("500 ml ·") ?? false)

        let unknown = map([drink("kombucha"), ParsedItem(kind: .other, text: "a sandwich")])
        XCTAssertEqual(unknown.drafts, [])
        XCTAssertEqual(unknown.notAdded, ["kombucha", "a sandwich"])
    }

    func testDisabledKindsAndClamping() {
        let all = [ParsedItem(kind: .sleep, text: "slept"), ParsedItem(kind: .activity, text: "walked"),
                   ParsedItem(kind: .sunlight, text: "sun")]
        let disabled = map(all, disabled: [.sleep, .activity, .sunlight])
        XCTAssertEqual(disabled.drafts, [])
        XCTAssertEqual(disabled.notAdded, ["slept", "walked", "sun"])

        guard case let .drink(_, quantity, volume, _)? =
                map([drink("coke", hour: 99, ml: 9000, quantity: 50)]).drafts.first?.payload else {
            return XCTFail("no drink")
        }
        XCTAssertEqual(quantity, 10)
        XCTAssertEqual(volume, 2000)

        let walk = map([ParsedItem(kind: .activity, activity: "walk", minutes: 9999)]).drafts.first
        XCTAssertTrue(walk?.detail.hasPrefix("1440 min") ?? false)
        let none = map([ParsedItem(kind: .activity, activity: "walk", minutes: -5)]).drafts.first
        XCTAssertTrue(none?.detail.hasPrefix("30 min (assumed)") ?? false)

        let night = map([ParsedItem(kind: .sleep, quality: 9)]).drafts.first
        XCTAssertEqual(night?.payload,
                       .sleep(start: date(9, 23), end: date(10, 7), quality: nil, typedTimes: false))

        let existing = SunlightEntry(day: date(10), minutes: 60, calendar: utc)
        let sun = map([ParsedItem(kind: .sunlight, minutes: 20), ParsedItem(kind: .sunlight)],
                      sunlight: [existing]).drafts
        XCTAssertEqual(sun.count, 1)
        XCTAssertEqual(sun.first?.payload, .sunlight(minutes: 35))
        XCTAssertTrue(sun.first?.detail.contains("replaces 60 min") ?? false)
    }
}

@MainActor
final class QuickEntryModelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var fake: FakeWellbeingAI!
    private var model: QuickEntryModel!

    private struct SaveFailed: Error {}

    private let allKinds = example + [ParsedItem(kind: .sunlight, text: "sun", minutes: 20)]

    override func setUp() async throws {
        container = try WellbeingContainerFactory.make(inMemory: true)
        context = ModelContext(container)
        context.autosaveEnabled = false
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        fake = FakeWellbeingAI()
        fake.items = allKinds
        model = QuickEntryModel(
            assistant: WellbeingAssistant(provider: fake, isEnabled: { true }),
            settings: WellbeingSettings(defaults: defaults), calendar: utc, now: { date(10, 18) })
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func submit(_ text: String = "slept badly, walked 30 minutes, coke at 4") async {
        model.text = text
        await model.submit(day: date(10), context: context)
    }

    /// Reads through a second context, so only saved values are seen.
    private func stored<E: PersistentModel>(_ type: E.Type) throws -> [E] {
        try ModelContext(container).fetch(FetchDescriptor<E>())
    }

    private func counts() throws -> [Int] {
        [try stored(Meal.self).count, try stored(Drink.self).count, try stored(SleepEntry.self).count,
         try stored(ActivityEntry.self).count, try stored(SunlightEntry.self).count]
    }

    private func draft(_ title: String) throws -> QuickEntryDraft {
        try XCTUnwrap(model.drafts.first { $0.title == title })
    }

    func testNothingSavedWithoutConfirmation() async throws {
        await submit()
        XCTAssertEqual(model.drafts.count, 4)
        XCTAssertEqual(model.text, "")
        XCTAssertEqual(try counts(), [0, 0, 0, 0, 0])
        XCTAssertFalse(context.hasChanges)

        model.discard(try draft("Sleep"))
        XCTAssertEqual(model.drafts.count, 3)
        model.reset()
        XCTAssertEqual(model.drafts, [])
        XCTAssertEqual(try counts(), [0, 0, 0, 0, 0])
        XCTAssertFalse(context.hasChanges)
    }

    func testConfirmSavesOnce() async throws {
        fake.items = allKinds.map { item in
            var item = item
            if item.kind == .drink { item.quantity = 2 }
            return item
        }
        await submit()
        let expected = [("Coca-Cola", [1, 2, 0, 0, 0]), ("Sleep", [1, 2, 1, 0, 0]),
                        ("Walk", [1, 2, 1, 1, 0]), ("Sunlight", [1, 2, 1, 1, 1])]
        for (title, after) in expected {
            let one = try draft(title)
            XCTAssertTrue(model.confirm(one, context: context), title)
            XCTAssertFalse(model.confirm(one, context: context), title)
            XCTAssertEqual(try counts(), after, title)
        }
        let cola = try XCTUnwrap(try stored(Drink.self).first)
        XCTAssertEqual(cola.volume, 330)
        XCTAssertEqual(cola.calories, 42 * 3.3, accuracy: 0.001)
        XCTAssertEqual(cola.caffeineMg ?? 0, 33, accuracy: 0.001)
        XCTAssertEqual(cola.timestamp, date(10, 16))
        XCTAssertEqual(cola.meal?.drinks?.count, 2)
        XCTAssertEqual(try stored(SleepEntry.self).first?.quality, 2)
        XCTAssertEqual(try stored(ActivityEntry.self).first?.start, date(10, 17, 30))
        XCTAssertEqual(try stored(SunlightEntry.self).first?.minutes, 20)
    }

    func testConfirmUpdatesExistingNightAndSuggestedActivity() async throws {
        let store = WellbeingStore(context: context, calendar: utc)
        try store.save(SleepEntry(start: date(9, 22), end: date(10, 6), asleepMinutes: 450,
                                  source: .appleHealth, externalID: "night", status: .suggested))
        try store.save(ActivityEntry(kind: .walk, start: date(10, 9), durationMinutes: 30,
                                     source: .appleHealth, externalID: "walk", status: .suggested))
        try store.save(SunlightEntry(day: date(10), minutes: 60, calendar: utc))
        fake.items = [
            ParsedItem(kind: .sleep, quality: 2),
            ParsedItem(kind: .activity, activity: "walk", minutes: 30, hour: 9),
            ParsedItem(kind: .sunlight, minutes: 20)
        ]
        await submit()
        for one in model.drafts {
            XCTAssertTrue(model.confirm(one, context: context))
        }
        let nights = try stored(SleepEntry.self)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(nights.first?.quality, 2)
        XCTAssertEqual(nights.first?.status, .confirmed)
        XCTAssertEqual(nights.first?.asleepMinutes, 450)
        XCTAssertEqual(nights.first?.start, date(9, 22))
        let walks = try stored(ActivityEntry.self)
        XCTAssertEqual(walks.count, 1)
        XCTAssertEqual(walks.first?.status, .confirmed)
        XCTAssertEqual(try stored(SunlightEntry.self).map(\.minutes), [20])
    }

    func testFailedSaveLeavesNothingPending() async throws {
        await submit()
        for one in model.drafts {
            XCTAssertFalse(model.confirm(one, context: context, persist: { _ in throw SaveFailed() }))
        }
        XCTAssertEqual(model.drafts.count, 4)
        XCTAssertNotNil(model.message)
        // A later save, such as of a meal, must not bring any of them along.
        try context.save()
        XCTAssertEqual(try counts(), [0, 0, 0, 0, 0])
    }

    func testParseErrorAndStaleDay() async throws {
        fake.items = nil
        await submit("walked")
        XCTAssertEqual(model.message, "Couldn't read that. Use Quick add.")
        XCTAssertEqual(model.text, "walked")
        XCTAssertEqual(model.drafts, [])
        XCTAssertFalse(model.isParsing)

        fake.items = example
        fake.whileParsing = { self.model.reset() }
        await submit()
        XCTAssertEqual(model.drafts, [])
        XCTAssertFalse(model.isParsing)
        XCTAssertNil(model.message)
    }
}
