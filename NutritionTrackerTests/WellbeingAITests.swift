import XCTest

// Like the other test files, the sources under test are compiled into the bundle.

private let text = InsightText(locale: Locale(identifier: "en_US"))

private func finding(_ factor: InsightFactor, _ outcome: InsightOutcome, _ difference: Double,
                     split: Double? = 2) -> Finding {
    Finding(factor: factor, outcome: outcome, difference: difference,
            withDays: Array(repeating: Date(), count: 9), withoutDays: Array(repeating: Date(), count: 17),
            splitValue: split)
}

private func report(_ findings: [Finding], _ status: InsightStatus = .patterns) -> InsightReport {
    InsightReport(periodDays: 30, findings: findings, status: status, coverage: Coverage(meals: 12))
}

private let twoFindings = report([finding(.lateCaffeine, .sleepMinutes, -40),
                                  finding(.alcohol, .sleepQuality, -0.8)])

final class SummaryCheckTests: XCTestCase {
    private let facts = "Looking at the last 30 days of your own data. On days with caffeine after 3 pm, "
        + "you slept 40 minutes less (9 days vs 17). Sleep quality was 0,8 points lower."

    private func accepts(_ sentence: String) -> Bool {
        SummaryCheck.accepts("Here is what your data shows. " + sentence, facts: facts)
    }

    func testAcceptsFiguresFromFindings() {
        XCTAssertTrue(accepts("After 3 pm caffeine, you slept 40 minutes less, on 9 days against 17."))
        XCTAssertTrue(accepts("Sleep quality was 0,8 points lower."))
    }

    func testRejectsAlteredFigures() {
        for sentence in [
            "You slept 45 minutes less.", "Quality was 4.0 points lower.", "Caffeine after 15:00 matters.",
            "Caffeine after 3 am matters.", "You slept 40 minutes less on 12 days.",
            "You slept forty minutes less.", "This happened twice as often.", "Sleep was 20% shorter.",
            "You slept ½ hour less."
        ] {
            XCTAssertFalse(accepts(sentence), sentence)
        }
    }

    func testRejectsAdviceCausesDiagnosisAndLength() {
        for sentence in ["You slept less because of caffeine.", "You should stop earlier.",
                         "This looks like insomnia."] {
            XCTAssertFalse(accepts(sentence), sentence)
        }
        XCTAssertFalse(SummaryCheck.accepts("Only one sentence here.", facts: facts))
        XCTAssertFalse(SummaryCheck.accepts("A day. A day. A day. A day. A day.", facts: facts))
        XCTAssertFalse(SummaryCheck.accepts("", facts: facts))
        XCTAssertEqual(SummaryCheck.sentenceCount("Lower by 0.8 points at 9:10. That is all."), 2)
    }
}

final class WellbeingAssistantTests: XCTestCase {
    private let reports = [
        twoFindings, report([], .needsNights(3)), report([], .needsVariety), report([], .noPatterns)
    ]

    private func assistant(_ fake: FakeWellbeingAI, enabled: Bool = true) -> WellbeingAssistant {
        WellbeingAssistant(provider: fake, isEnabled: { enabled })
    }

    private func assertTemplate(_ assistant: WellbeingAssistant, _ fake: FakeWellbeingAI) async throws {
        for report in reports {
            let shown = await assistant.summary(for: report, text: text)
            XCTAssertEqual(shown, TemplateAI.request(for: report, text: text).template)
            XCTAssertFalse(shown.isEmpty)
        }
        XCTAssertFalse(assistant.canQuickEnter)
        let items = try await assistant.parse("coke at 4")
        XCTAssertEqual(items, [])
        XCTAssertTrue(fake.summaryRequests.isEmpty)
        XCTAssertTrue(fake.parsed.isEmpty)
    }

    func testUnavailableShowsTemplate() async throws {
        for reason in AIUnavailableReason.allCases {
            let fake = FakeWellbeingAI()
            fake.availability = .unavailable(reason)
            fake.summaryText = "Model words. More model words."
            try await assertTemplate(assistant(fake), fake)
        }
    }

    func testDisabledSwitchShowsTemplate() async throws {
        let fake = FakeWellbeingAI()
        fake.summaryText = "Model words. More model words."
        try await assertTemplate(assistant(fake, enabled: false), fake)
    }

    func testModelTextUsedOnlyWhenValid() async {
        let fake = FakeWellbeingAI()
        let template = TemplateAI.request(for: twoFindings, text: text).template
        let good = "You slept 40 minutes less after late caffeine. Alcohol went with worse sleep."
        fake.summaryText = good
        var shown = await assistant(fake).summary(for: twoFindings, text: text)
        XCTAssertEqual(shown, good)

        for bad in ["You slept 50 minutes less. That is all.", "You should sleep. Really.", nil] {
            fake.summaryText = bad
            shown = await assistant(fake).summary(for: twoFindings, text: text)
            XCTAssertEqual(shown, template)
        }

        let calls = fake.summaryRequests.count
        _ = await assistant(fake).summary(for: report([], .noPatterns), text: text)
        XCTAssertEqual(fake.summaryRequests.count, calls)
    }

    func testTemplateText() {
        let request = TemplateAI.request(for: twoFindings, text: text)
        XCTAssertTrue((2...4).contains(SummaryCheck.sentenceCount(request.template)))
        XCTAssertTrue(SummaryCheck.accepts(request.template, facts: request.facts))
        XCTAssertTrue(request.template.contains("30 days"))
        XCTAssertEqual(TemplateAI.request(for: report([], .needsNights(3)), text: text).template,
                       "3 more nights to go. Meals logged on 12 of 30 days.")
    }

    func testPromptHasNoAdviceOrCauseWording() {
        for factor in InsightFactor.allCases {
            for outcome in InsightOutcome.allCases {
                for difference in [-40.0, 40.0] {
                    var one = finding(factor, outcome, difference)
                    one.companions = [Companion(factor: .alcohol, inverse: false)]
                    let facts = TemplateAI.request(for: report([one]), text: text).facts.lowercased()
                    for stem in SummaryCheck.bannedStems {
                        XCTAssertNil(facts.range(of: "\\b" + stem, options: .regularExpression),
                                     "\(stem) in \(facts)")
                    }
                }
            }
        }
    }

    func testInputAndItemsAreCapped() async throws {
        let fake = FakeWellbeingAI()
        fake.items = Array(repeating: ParsedItem(kind: .other), count: 20)
        let items = try await assistant(fake).parse("  " + String(repeating: "a", count: 900))
        XCTAssertEqual(items.count, WellbeingAssistant.maximumItems)
        XCTAssertEqual(fake.parsed.first?.count, WellbeingAssistant.maximumInputLength)
        let empty = try await assistant(fake).parse("   ")
        XCTAssertEqual(empty, [])
        XCTAssertEqual(fake.parsed.count, 1)
    }

    func testTemplateProviderCannotReadSentences() {
        let assistant = WellbeingAssistant(provider: TemplateAI(availability: .available), isEnabled: { true })
        XCTAssertFalse(assistant.canQuickEnter)
    }
}
