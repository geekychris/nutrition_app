import XCTest

/// Adding a drink takes taps only. Runs offline on an in-memory store (`-uiTesting`).
final class DrinkFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-measurementUnit", "Metric"]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Scrolls until the element can be tapped, so small simulators pass too.
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(element.exists, "\(element) not found", file: file, line: line)
        element.tap()
    }

    private func openNewMeal() {
        // Not `tabBars`: on a wide iPhone the tabs are in a side toolbar.
        tap(app.buttons["Meals"].firstMatch)
        tap(app.buttons["plus"].firstMatch)
    }

    private func openDrinkSheet() {
        tap(app.buttons["Add Drink"])
        XCTAssertTrue(app.navigationBars["Add Drink"].waitForExistence(timeout: 5))
    }

    /// A row of the meal editor, whose second line starts with the volume.
    private func assertAdded(_ name: String, volume: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", volume + " |")).firstMatch
        for _ in 0..<4 where !row.exists {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(volume) drink", file: file, line: line)
        XCTAssertTrue(app.staticTexts[name].firstMatch.exists, "no \(name)", file: file, line: line)
    }

    func testAddCoffeeNoTyping() {
        openNewMeal()
        openDrinkSheet()
        tap(element("drinkRow.Latte"))
        tap(element("serving.Grande"))
        XCTAssertTrue(element("drinkSummary").label.hasPrefix("Grande Latte · "))

        // Form rows are made as they scroll into view, so look at the bottom both times.
        app.swipeUp()
        XCTAssertFalse(element("drinkCalories").exists, "numbers should start hidden")
        tap(element("drinkEdit"))
        let calories = element("drinkCalories")
        for _ in 0..<4 where !calories.exists {
            app.swipeUp()
        }
        XCTAssertTrue(calories.waitForExistence(timeout: 5))
        XCTAssertTrue(calories.isEnabled)

        tap(element("drinkSave"))
        assertAdded("Latte", volume: "473 ml")

        openDrinkSheet()
        XCTAssertTrue(app.staticTexts["Recent"].exists || app.staticTexts["RECENT"].exists,
                      "the drink of the unsaved meal should be listed as recent")
        tap(element("quickAdd.Latte"))
        XCTAssertTrue(app.navigationBars["New Meal"].waitForExistence(timeout: 5))
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "473 ml |"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 5), "quick add did not add a second latte")
    }

    func testAddBeerNoTyping() {
        openNewMeal()
        openDrinkSheet()
        tap(element("drinkRow.Beer (Regular)"))
        tap(element("serving.Pint"))
        tap(element("drinkSave"))
        assertAdded("Beer (Regular)", volume: "473 ml")

        openDrinkSheet()
        tap(element("quickAdd.Beer (Regular)"))
        XCTAssertTrue(app.navigationBars["New Meal"].waitForExistence(timeout: 5))
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "473 ml |"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 5), "quick add did not add a second beer")
    }
}
