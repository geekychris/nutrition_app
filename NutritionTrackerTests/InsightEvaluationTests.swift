#if DEBUG
import XCTest
import SwiftData

// The engine is judged against the Scenario Lab's answer keys, through the same session,
// store, loader and engine the app uses.

private let endDay = LocalDay(year: 2026, month: 6, day: 30)
private let periodDays = 90

/// The factor a planted effect should show up as.
private func insightFactor(_ factor: Factor) -> InsightFactor {
    switch factor {
    case .lateCaffeine: return .lateCaffeine
    case .eveningAlcohol: return .alcohol
    case .lateBedtime: return .lateBedtime
    case .activeDay: return .activeMinutes
    case .highStress: return .stress
    case .lowSunlight: return .sunlight
    }
}

/// Whether the finding shows the planted effect, directly or through a companion.
private func shows(_ finding: Finding, _ effect: Effect) -> Bool {
    let outcome: InsightOutcome = effect.outcome == .sleepMinutes ? .sleepMinutes : .sleepQuality
    guard finding.outcome == outcome else { return false }
    // "Low sunlight" is planted; the finding compares more sunlight with less.
    let expected = effect.factor == .lowSunlight ? -effect.delta : effect.delta
    let wanted = insightFactor(effect.factor)
    if finding.factor == wanted { return finding.difference * expected > 0 }
    return finding.companions.contains {
        $0.factor == wanted && ($0.inverse ? -finding.difference : finding.difference) * expected > 0
    }
}

private struct Run {
    var seed: UInt64
    var report: InsightReport
    var days: [DayRecord]
    var calendar: Calendar
    var today: Date
}

@MainActor
private func evaluate(_ scenario: Scenario, seed: UInt64, session: ScenarioSession) throws -> Run {
    var scenario = scenario
    scenario.seed = seed
    let zone = TimeZone(identifier: scenario.timeZone ?? "UTC")!
    let calendar = LocalDay.calendar(zone)
    try session.load(scenario, endDay: endDay, timeZone: zone, calendar: calendar)
    let container = try XCTUnwrap(session.loaded?.container)
    let input = try InsightLoader.load(container: container, disabled: [], calendar: calendar)
    let days = InsightDays.build(input, calendar: calendar)
    let end = scenario.endDate.flatMap { LocalDay($0) } ?? endDay
    let today = end.date(in: zone)
    let report = InsightEngine.analyse(days, periodDays: periodDays, today: today, calendar: calendar)
    return Run(seed: seed, report: report, days: days, calendar: calendar, today: today)
}

@MainActor
private func runs(_ scenario: Scenario, count: Int, session: ScenarioSession) throws -> [Run] {
    try (0..<count).map { index in
        try autoreleasepool { try evaluate(scenario, seed: scenario.seed + 1000 * UInt64(index), session: session) }
    }
}

private final class EvaluationBundle {}

private func scenarios() throws -> [Scenario] {
    try ScenarioCatalog.load(from: Bundle(for: EvaluationBundle.self))
}

final class InsightEvaluationTests: XCTestCase {
    /// How many of the five fixed seeds found each planted effect when this was written.
    /// Floors, not targets: the 80% target is judged over 100 seeds (build/insights-evaluation.md).
    private let floors: [String: Int] = [
        "active-days/activeDay/sleepMinutes": 4,
        "active-days/activeDay/sleepQuality": 5,
        "confounded/lateBedtime/sleepQuality": 5,
        "evening-alcohol/eveningAlcohol/sleepQuality": 5,
        "late-caffeine/lateCaffeine/sleepMinutes": 5,
        "late-caffeine-mild/lateCaffeine/sleepMinutes": 0,
        "low-sunlight/lowSunlight/sleepMinutes": 4,
        "new-user/lateCaffeine/sleepMinutes": 0,
        "sparse-logger/lateCaffeine/sleepMinutes": 1,
        "stressful-weeks/highStress/sleepMinutes": 4,
        "stressful-weeks/highStress/sleepQuality": 5,
        "two-causes/lateCaffeine/sleepMinutes": 5,
        "two-causes/highStress/sleepMinutes": 5
    ]

    @MainActor
    func testEveryScenarioFixedSeeds() throws {
        let session = ScenarioSession()
        var seen: Set<String> = []
        for scenario in try scenarios() {
            let results = try runs(scenario, count: 5, session: session)
            seen.insert(scenario.id)
            for effect in scenario.effects {
                let key = "\(scenario.id)/\(effect.factor.rawValue)/\(effect.outcome.rawValue)"
                let found = results.filter { run in run.report.findings.contains { shows($0, effect) } }.count
                if let floor = floors[key] {
                    XCTAssertGreaterThanOrEqual(found, floor, key)
                } else {
                    XCTFail("no floor for \(key)")
                }
            }
            switch scenario.id {
            case "nothing-going-on":
                XCTAssertEqual(results.flatMap(\.report.findings), [])
            case "new-user":
                for run in results {
                    XCTAssertEqual(run.report.findings, [])
                    guard case .needsNights = run.report.status else { return XCTFail("\(run.report.status)") }
                }
            case "shift-worker":
                for run in results {
                    XCTAssertEqual(run.report.coverage.sleep, 90)
                    XCTAssertEqual(run.report.coverage.meals, 90)
                }
            case "traveller":
                for run in results {
                    XCTAssertEqual(run.report.coverage.sleep, 90)
                    XCTAssertEqual(run.report.coverage.meals, 90)
                }
            case "confounded":
                for run in results {
                    let named = run.report.findings.filter { $0.outcome == .sleepQuality }.flatMap {
                        [$0.factor] + $0.companions.map(\.factor)
                    }
                    XCTAssertTrue(named.contains(.alcohol) && named.contains(.lateBedtime), "seed \(run.seed): \(named)")
                }
            default:
                break
            }
        }
        XCTAssertEqual(seen.count, 13)
    }

    @MainActor
    func testShiftWorkerDays() throws {
        let scenario = try XCTUnwrap(scenarios().first { $0.id == "shift-worker" })
        let result = try evaluate(scenario, seed: scenario.seed, session: ScenarioSession())
        let data = ScenarioGenerator.generate(scenario, endDay: endDay, timeZone: result.calendar.timeZone)
        let byDay = Dictionary(uniqueKeysWithValues: result.days.map { ($0.day, $0) })
        var nightCoffees = 0
        for day in Set(data.meals.map(\.day)) {
            let record = try XCTUnwrap(byDay[day.date(in: result.calendar.timeZone)])
            let meals = data.meals.filter { $0.day == day }
            let drinks = meals.flatMap(\.drinks)
            // The generator's day is the one before the 08:30 bedtime, so nothing is lost or counted twice.
            XCTAssertEqual(record.caffeineTotal, drinks.reduce(0) { $0 + $1.caffeineMg }, "\(day)")
            XCTAssertGreaterThan(record.lastMealMinute ?? 0, 1440 + 2 * 60, "the 03:00 meal")
            if drinks.contains(where: { $0.time >= day.date(minutes: 1440, in: result.calendar.timeZone) }) {
                nightCoffees += 1
                XCTAssertGreaterThan(record.lastCaffeineMinute ?? 0, 1440)
            }
            XCTAssertNotNil(record.sleepMinutes)
        }
        XCTAssertGreaterThan(nightCoffees, 20)
    }

    @MainActor
    func testTravellerAndDSTDays() throws {
        let scenario = try XCTUnwrap(scenarios().first { $0.id == "traveller" })
        XCTAssertEqual(scenario.timeZone, "America/New_York")
        let result = try evaluate(scenario, seed: scenario.seed, session: ScenarioSession())
        let nights = result.days.filter { $0.sleepMinutes != nil }.map(\.day)
        let end = try XCTUnwrap(LocalDay("2026-04-15"))
        let expected = (0..<90).map { end.adding(days: $0 - 90).date(in: result.calendar.timeZone) }
        XCTAssertEqual(nights, expected)
    }

    // MARK: - The full report (opt-in)

    /// The 100-seed counts before NUTRA-20, when activity and sunlight were split at the median.
    private let before: (found: [String: Int], falseSeeds: [String: Int]) = (
        found: [
            "active-days/activeDay/sleepMinutes": 18,
            "active-days/activeDay/sleepQuality": 56,
            "confounded/lateBedtime/sleepQuality": 100,
            "evening-alcohol/eveningAlcohol/sleepQuality": 100,
            "late-caffeine/lateCaffeine/sleepMinutes": 98,
            "late-caffeine-mild/lateCaffeine/sleepMinutes": 3,
            "low-sunlight/lowSunlight/sleepMinutes": 69,
            "new-user/lateCaffeine/sleepMinutes": 0,
            "sparse-logger/lateCaffeine/sleepMinutes": 17,
            "stressful-weeks/highStress/sleepMinutes": 82,
            "stressful-weeks/highStress/sleepQuality": 99,
            "two-causes/lateCaffeine/sleepMinutes": 97,
            "two-causes/highStress/sleepMinutes": 89
        ],
        falseSeeds: [
            "active-days": 1, "confounded": 0, "evening-alcohol": 0, "late-caffeine": 1,
            "late-caffeine-mild": 3, "low-sunlight": 1, "new-user": 0, "nothing-going-on": 1,
            "shift-worker": 0, "sparse-logger": 1, "stressful-weeks": 4, "traveller": 1, "two-causes": 2
        ])

    /// Run with `TEST_RUNNER_INSIGHTS_FULL=1`; see DEVELOPER_GUIDE.md.
    @MainActor
    func testFullEvaluationReport() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["INSIGHTS_FULL"] == "1",
                          "set TEST_RUNNER_INSIGHTS_FULL=1 to write build/insights-evaluation.md")
        let seeds = 100
        let session = ScenarioSession()
        var planted = ["| Scenario | Planted effect | Before | Found | 80% target |", "|---|---|---|---|---|"]
        var falseRows = ["| Scenario | Before | Seeds with a false finding | False findings (factor → outcome: seeds) |",
                         "|---|---|---|---|"]
        var texts: [String] = []
        var coverage: [String] = []
        var nothingRate = 0

        for scenario in try scenarios() {
            let results = try runs(scenario, count: seeds, session: session)
            let base = results[0]
            let text = InsightText(locale: Locale(identifier: "en_US"), calendar: base.calendar)
            let clear = scenario.expectation.kind == .findEffects || scenario.id == "confounded"

            for effect in scenario.effects {
                let found = results.filter { run in run.report.findings.contains { shows($0, effect) } }.count
                let target = clear ? (found * 100 >= 80 * seeds ? "met" : "**MISSED**") : "none"
                let key = "\(scenario.id)/\(effect.factor.rawValue)/\(effect.outcome.rawValue)"
                let old = try XCTUnwrap(before.found[key], key)
                planted.append("| \(scenario.id) | \(effect.factor.rawValue) → \(effect.outcome.rawValue) "
                               + "| \(old)/\(seeds) | \(found)/\(seeds) | \(target) |")
            }

            var falseSeeds: [UInt64] = []
            var kinds: [String: [UInt64]] = [:]
            var examples: [String: (UInt64, Finding)] = [:]
            for run in results {
                let wrong = run.report.findings.filter { finding in
                    !scenario.effects.contains { shows(finding, $0) }
                }
                if !wrong.isEmpty { falseSeeds.append(run.seed) }
                for finding in wrong {
                    let way = finding.difference > 0 ? "higher" : "lower"
                    let kind = "\(finding.factor.rawValue) → \(finding.outcome.rawValue) (\(way))"
                    kinds[kind, default: []].append(run.seed)
                    if examples[kind] == nil { examples[kind] = (run.seed, finding) }
                }
            }
            if scenario.id == "nothing-going-on" { nothingRate = results.filter { !$0.report.findings.isEmpty }.count }
            let listed = kinds.keys.sorted().map { "\($0): \(kinds[$0]!.map(String.init).joined(separator: ", "))" }
            let old = try XCTUnwrap(before.falseSeeds[scenario.id], scenario.id)
            falseRows.append("| \(scenario.id) | \(old)/\(seeds) | \(falseSeeds.count)/\(seeds) | "
                             + (listed.isEmpty ? "none" : listed.joined(separator: "; ")) + " |")

            texts.append("### \(scenario.name) (`\(scenario.id)`, seed \(base.seed))")
            texts.append("")
            if let status = text.status(base.report) { texts.append("> \(status)") }
            for finding in base.report.findings {
                texts.append("> **\(text.title(finding))**  ")
                texts.append("> \(text.detail(finding))")
                texts.append(">")
            }
            texts.append("")
            texts.append(contentsOf: comparisonExample(base, text))
            for kind in examples.keys.sorted() {
                let (seed, finding) = examples[kind]!
                texts.append("False finding, seed \(seed): **\(text.title(finding))** — \(text.detail(finding))")
                texts.append("")
            }

            if ["sparse-logger", "new-user", "shift-worker", "traveller"].contains(scenario.id) {
                coverage.append("- `\(scenario.id)`: " + text.coverage(base.report).joined(separator: "; ") + ".")
            }
        }

        let nothingMet = nothingRate * 100 <= 5 * seeds ? "met" : "**MISSED**"
        var lines = [
            "# Insights evaluation",
            "",
            "Written by `InsightEvaluationTests.testFullEvaluationReport`; do not edit by hand.",
            "",
            "Every built-in Scenario Lab scenario, \(seeds) seeds each (scenario seed + 1000·i), last "
                + "\(periodDays) days, last wake day 2026-06-30 unless the scenario sets one, UTC unless it sets a zone.",
            "",
            "## Rules",
            "",
            "- A night belongs to the day 12 hours before it began; food, drink and activity since the previous "
                + "night (at most 24 hours) belong to that day. Missing data is missing, never zero, with one "
                + "exception, for the activity comparison (below).",
            "- With/without: caffeine after 3 pm, alcohol, a bedtime more than an hour later than the median. "
                + "High/low by the period median: caffeine total, last meal time and size, stress.",
            "- Active minutes and sunlight are split at 30 minutes (high = at least 30), or at the median when "
                + "either side would have fewer than 5 days.",
            "- There is no way to log a rest day, so a day with no activity counts as 0 active minutes when "
                + "activity was recorded in the 7 days before it, unless an activity suggestion for the day is "
                + "waiting for review.",
            "- Shown only with at least 14 usable days, 5 in each group, a difference of at least 30 minutes or "
                + "0.5 points, and a permutation test (4999 shuffles) at 0.05 divided by the number of "
                + "comparisons (Bonferroni). At most five.",
            "- Factors with |phi| of 0.7 or more are named together.",
            "- A planted effect counts as found when a finding with that outcome and direction names the factor. "
                + "Every other finding counts as false, including a planted factor on an outcome it was not "
                + "planted on.",
            "",
            "## Planted effects",
            ""
        ]
        lines += planted
        lines += [
            "",
            "The targets cover the `findEffects` scenarios and `confounded`.",
            "The 30-minute lines equal the generator's own thresholds (30 minutes or more of activity, under 30 "
                + "minutes of daylight), so the Lab confirms the implementation but cannot validate the thresholds "
                + "for real people.",
            "Before: activity and sunlight were split at the person's median, which mixed days with and without "
                + "the planted effect in one group, and days with no activity recorded were left out.",
            "",
            "## Nothing going on",
            "",
            "Seeds with any finding: \(nothingRate)/\(seeds), before "
                + "\(before.falseSeeds["nothing-going-on"] ?? 0)/\(seeds) (target at most 5%): \(nothingMet).",
            "",
            "## False findings",
            ""
        ]
        lines += falseRows
        lines += ["", "## What is logged (base seed)", ""]
        lines += coverage
        lines += [
            "",
            "## Known limitations",
            "",
            "- Meals store no time zone, so clock times are read in the current one: after travel, “after 3 pm” "
                + "can be misjudged.",
            "- The permutation test treats days as independent; effects that run over several days (a stressful "
                + "week) look more certain than they are.",
            "",
            "## What the user sees (base seed)",
            "",
            "Footer on the screen: “\(InsightText.footer)”",
            ""
        ]
        lines += texts

        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/insights-evaluation.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// The latest day that differs from its typical one, or else what the last day says.
    private func comparisonExample(_ run: Run, _ text: InsightText) -> [String] {
        let days = run.days.map(\.day).filter { $0 < run.today }
        let compared = days.reversed().lazy.map {
            ($0, DayComparison.compare(day: $0, days: run.days, calendar: run.calendar))
        }
        let different = compared.first { if case .differences = $0.1 { return true } else { return false } }
        guard let (day, result) = different ?? compared.first else { return [] }
        let date = LocalDay(day, timeZone: run.calendar.timeZone)
        var lines = [String(format: "What was different on %04d-%02d-%02d:", date.year, date.month, date.day), ""]
        if case .differences(let differences) = result {
            lines += differences.map { "- \(text.line($0))" }
        } else if let message = text.message(result) {
            lines.append("- \(message)")
        }
        return lines + [""]
    }
}
#endif
