import Foundation
import SwiftData

/// Typed quick entry. Drafts live only here: nothing is stored until one is confirmed.
@MainActor
final class QuickEntryModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var drafts: [QuickEntryDraft] = []
    @Published private(set) var notAdded: [String] = []
    @Published private(set) var isParsing = false
    @Published private(set) var message: String?

    let assistant: WellbeingAssistant
    private let settings: WellbeingSettings
    private let calendar: Calendar
    private let now: () -> Date
    /// Bumped by every submit and reset, so that a late answer is dropped.
    private var generation = 0

    init(assistant: WellbeingAssistant = .system, settings: WellbeingSettings = .shared,
         calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.assistant = assistant
        self.settings = settings
        self.calendar = calendar
        self.now = now
    }

    func submit(day: Date, context: ModelContext, unit: MeasurementUnit = .metric) async {
        let typed = text
        guard !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        generation += 1
        let mine = generation
        drafts = []
        notAdded = []
        message = nil
        isParsing = true
        do {
            let items = try await assistant.parse(typed)
            guard mine == generation else { return }
            isParsing = false
            let store = WellbeingStore(context: context, calendar: calendar)
            let result = QuickEntryMapper.map(items, in: QuickEntryContext(
                day: day, now: now(), calendar: calendar,
                sleep: try context.fetch(FetchDescriptor<SleepEntry>()),
                activities: try context.fetch(FetchDescriptor<ActivityEntry>()),
                sunlight: try SunlightRules.rows(on: day, store: store),
                disabled: settings.disabled, unit: unit))
            drafts = result.drafts
            notAdded = result.notAdded
            if result.drafts.isEmpty {
                if result.notAdded.isEmpty { message = "Nothing to add was found." }
            } else if text == typed {
                text = ""
            }
        } catch {
            guard mine == generation else { return }
            isParsing = false
            message = "Couldn't read that. Use Quick add."
        }
    }

    /// Saves one draft. A second tap on the same card does nothing.
    @discardableResult
    func confirm(_ draft: QuickEntryDraft, context: ModelContext,
                 persist: (ModelContext) throws -> Void = { try $0.save() }) -> Bool {
        guard draft.problem == nil,
              let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return false }
        drafts.remove(at: index)
        message = nil
        do {
            try save(draft, context: context, persist: persist)
            return true
        } catch {
            drafts.insert(draft, at: min(index, drafts.count))
            message = "Could not save: \(error.localizedDescription)"
            return false
        }
    }

    func discard(_ draft: QuickEntryDraft) {
        drafts.removeAll { $0.id == draft.id }
    }

    /// Drops the drafts and any answer still on its way; the typed text stays.
    func reset() {
        generation += 1
        drafts = []
        notAdded = []
        message = nil
        isParsing = false
    }

    private func save(_ draft: QuickEntryDraft, context: ModelContext,
                      persist: (ModelContext) throws -> Void) throws {
        switch draft.payload {
        case let .sleep(start, end, quality, typedTimes):
            // Looked up now: the night may have changed since the draft was made.
            let night = QuickEntryMapper.night(
                on: draft.day, in: try context.fetch(FetchDescriptor<SleepEntry>()), calendar: calendar)
            try SleepRules.save(
                editing: night,
                start: typedTimes ? start : night?.start ?? start,
                end: typedTimes ? end : night?.end ?? end,
                quality: quality ?? night?.quality, note: night?.note ?? "",
                context: context, calendar: calendar, persist: persist)

        case let .activity(kind, minutes, start, typedStart):
            try ActivityRules.log(
                UsualActivity(kind: kind, minutes: minutes), day: draft.day,
                start: typedStart ? start : nil,
                context: context, now: now(), calendar: calendar, persist: persist)

        case let .sunlight(minutes):
            try SunlightRules.set(minutes, day: draft.day, context: context,
                                  calendar: calendar, persist: persist)

        case let .drink(template, quantity, volumeMl, time):
            // The shape the meal editor saves: a meal holding its drinks.
            let meal = Meal(name: template.name, timestamp: time)
            context.insert(meal)
            let factor = volumeMl / 100
            let drinks = (0..<quantity).map { _ in
                let drink = Drink(
                    name: template.name, volume: volumeMl,
                    nutrition: NutritionInfo(
                        carbohydrates: template.nutritionPer100ml.carbohydrates * factor,
                        protein: template.nutritionPer100ml.protein * factor,
                        calories: template.nutritionPer100ml.calories * factor),
                    isAlcoholic: template.isAlcoholic, timestamp: time,
                    caffeineMg: template.caffeineMg(forVolumeMl: volumeMl))
                context.insert(drink)
                drink.meal = meal
                return drink
            }
            do {
                try persist(context)
            } catch {
                // No rollback: the context is shared with what else is being edited
                drinks.forEach(context.delete)
                context.delete(meal)
                throw error
            }
        }
    }
}
