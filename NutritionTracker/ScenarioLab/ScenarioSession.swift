#if DEBUG
import Foundation
import SwiftData

struct RecordCounts: Equatable {
    var meals: Int
    var foods: Int
    var drinks: Int
    var sleeps: Int
    var activities: Int
    var sunlight: Int
    var stress: Int
    var measurements: Int

    init(_ data: GeneratedData) {
        meals = data.meals.count
        foods = data.meals.reduce(0) { $0 + $1.foods.count }
        drinks = data.meals.reduce(0) { $0 + $1.drinks.count }
        sleeps = data.sleeps.count
        activities = data.activities.count
        sunlight = data.sunlight.count
        stress = data.stress.count
        measurements = data.measurements.count
    }
}

struct LoadedScenario {
    let id = UUID()
    let scenario: Scenario
    let container: ModelContainer
    let answerKey: AnswerKey
    let counts: RecordCounts
    let stressSuggestion: StressSuggestion?
}

/// The Lab's state. It only ever writes to containers it makes itself: in memory, with
/// CloudKit off. It never holds the user's own container.
@MainActor
final class ScenarioSession: ObservableObject {
    /// The sliders' state, kept here because the views are rebuilt on load.
    @Published var draft: ScenarioDraft?
    @Published private(set) var loaded: LoadedScenario?

    /// Kept until the next load, so views being torn down never touch a freed store.
    private var previous: ModelContainer?

    /// On failure the current state is left as it was.
    func load(_ scenario: Scenario, endDay: LocalDay, timeZone: TimeZone, calendar: Calendar) throws {
        try scenario.validate()
        let data = ScenarioGenerator.generate(scenario, endDay: endDay, timeZone: timeZone)
        let container = try WellbeingContainerFactory.make(inMemory: true)
        try ScenarioLoader.load(data, into: container.mainContext, calendar: calendar)
        let today = scenario.endDate.flatMap { LocalDay($0) } ?? endDay
        let signals = ScenarioGenerator.stressSignals(data, seed: scenario.seed, today: today,
                                                      timeZone: calendar.timeZone)
        let suggestion = try ScenarioLoader.loadSuggestion(signals, today: today, into: container.mainContext,
                                                           calendar: calendar)
        previous = loaded?.container
        loaded = LoadedScenario(scenario: scenario, container: container, answerKey: data.answerKey,
                                counts: RecordCounts(data), stressSuggestion: suggestion)
    }

    func leave() {
        previous = loaded?.container
        loaded = nil
    }

    /// The container the app should show: the Lab's while a scenario is loaded.
    func activeContainer(real: ModelContainer) -> ModelContainer {
        loaded?.container ?? real
    }
}
#endif
