import Foundation
import SwiftData
import Combine

/// State of the morning check-in card. The rating and the tapped chips live only here:
/// nothing is stored until "Done".
@MainActor
final class MorningCheckInViewModel: ObservableObject {
    private let settings: MorningCheckInSettings
    private let wellbeing: WellbeingSettings
    private let calendar: Calendar
    private let now: () -> Date
    private let save: (ModelContext) throws -> Void
    /// The day the drafts were made for.
    private var draftDay: Date?

    @Published private(set) var night: MorningNight?
    @Published private(set) var candidates: [MorningCandidate] = []
    @Published private(set) var selected: [MorningChip: MorningDraft] = [:]
    @Published var quality: Int?
    @Published private(set) var isShown = false
    @Published var errorMessage: String?

    init(settings: MorningCheckInSettings = .shared,
         wellbeing: WellbeingSettings = .shared,
         calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init,
         save: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.settings = settings
        self.wellbeing = wellbeing
        self.calendar = calendar
        self.now = now
        self.save = save
    }

    /// The night the card holds, which Today then leaves out of its suggestions.
    var claimedNight: TodayViewModel.ClaimedNight? {
        guard isShown, let night else { return nil }
        switch night {
        case .offer: return .offer
        case .stored(let entry): return .stored(entry.persistentModelID)
        }
    }

    // MARK: - Loading

    func reload(context: ModelContext) {
        let now = now()
        let today = calendar.startOfDay(for: now)
        if draftDay != today {
            draftDay = today
            selected = [:]
            quality = nil
        }
        do {
            let store = WellbeingStore(context: context, calendar: calendar)
            let from = MorningCheckInRules.historyStart(now, calendar: calendar)
            candidates = MorningCheckInRules.candidates(
                drinks: try context.fetch(FetchDescriptor<Drink>(
                    predicate: #Predicate { $0.timestamp >= from })),
                meals: try context.fetch(FetchDescriptor<Meal>(
                    predicate: #Predicate { $0.timestamp >= from })),
                activities: try context.fetch(FetchDescriptor<ActivityEntry>()),
                stress: try context.fetch(FetchDescriptor<StressEntry>()),
                disabled: wellbeing.disabled, now: now, calendar: calendar)
            night = try MorningCheckInRules.lastNight(store: store, disabled: wellbeing.disabled, now: now)
            // Chips no longer offered were logged meanwhile.
            selected = selected.filter { chip, _ in candidates.contains { $0.chip == chip } }
            if night == nil { quality = nil }
            let wake = try MorningCheckInRules.wakeTime(store: store, now: now)
            isShown = settings.isEnabled && !settings.isHandled(now, calendar: calendar)
                && MorningCheckInRules.isTimeToShow(wake: wake, now: now, calendar: calendar)
                && (night != nil || !candidates.isEmpty)
        } catch {
            night = nil
            candidates = []
            isShown = false
            errorMessage = "Could not load the check-in: \(error.localizedDescription)"
        }
    }

    // MARK: - Chips

    func toggle(_ chip: MorningChip) {
        if selected[chip] != nil {
            selected[chip] = nil
        } else {
            selected[chip] = candidates.first { $0.chip == chip }?.draft
        }
    }

    /// Changes a tapped chip's values.
    func update(_ chip: MorningChip, _ draft: MorningDraft) {
        guard selected[chip] != nil else { return }
        selected[chip] = draft
    }

    /// Sets a tapped chip's time of day; it stays within yesterday.
    func setTime(_ chip: MorningChip, _ picked: Date) {
        let now = now()
        let time = MorningCheckInRules.date(
            clockOf: picked, yesterday: MorningCheckInRules.yesterday(now, calendar: calendar),
            now: now, calendar: calendar)
        switch selected[chip] {
        case .drink(var drink):
            drink.time = time
            selected[chip] = .drink(drink)
        case .meal(var meal):
            meal.time = time
            selected[chip] = .meal(meal)
        case let .activity(kind, minutes, _):
            selected[chip] = .activity(kind: kind, minutes: minutes, time: time)
        case .stress, nil:
            break
        }
    }

    // MARK: - Done and skip

    /// Stores what the card shows: the night and the tapped chips. Each is saved on its
    /// own, so after a failure the card keeps only what is still unsaved.
    func done(context: ModelContext) {
        guard isShown else { return }
        let day = draftDay
        let shown = nightKey
        // An earlier failure must not block trying again.
        errorMessage = nil
        reload(context: context)
        // Never write something the user has not seen.
        guard errorMessage == nil, draftDay == day, nightKey == shown else { return }
        do {
            try saveNight(context: context)
            for chip in MorningChip.allCases {
                guard let draft = selected[chip] else { continue }
                try store(draft, context: context)
                selected[chip] = nil
            }
        } catch {
            reload(context: context)
            errorMessage = "Could not save: \(error.localizedDescription)"
            return
        }
        finish()
    }

    /// Hides the card for the day and stores nothing.
    func skip() {
        guard isShown else { return }
        finish()
    }

    private func finish() {
        settings.markHandled(now(), calendar: calendar)
        selected = [:]
        quality = nil
        isShown = false
    }

    private struct NightKey: Equatable {
        var id: PersistentIdentifier?
        var start: Date
        var end: Date
    }

    private var nightKey: NightKey? {
        night.map {
            if case .stored(let entry) = $0 {
                return NightKey(id: entry.persistentModelID, start: entry.start, end: entry.end)
            }
            return NightKey(start: $0.entry.start, end: $0.entry.end)
        }
    }

    private func saveNight(context: ModelContext) throws {
        switch night {
        case .stored(let entry):
            guard entry.status != .confirmed || quality != nil else { return }
            try SleepRules.save(editing: entry, start: entry.start, end: entry.end,
                                quality: quality ?? entry.quality, note: entry.note,
                                context: context, calendar: calendar, persist: save)
        case .offer(let entry):
            entry.quality = quality
            try insert([entry], context: context) { context.insert(entry) }
        case nil:
            break
        }
    }

    private func store(_ draft: MorningDraft, context: ModelContext) throws {
        switch draft {
        case .drink(let value):
            // The shape the meal editor saves: a meal holding its drinks.
            let meal = Meal(name: value.name, timestamp: value.time)
            let drink = Drink(name: value.name, volume: value.volumeMl, nutrition: value.nutrition,
                              isAlcoholic: value.isAlcoholic, timestamp: value.time,
                              caffeineMg: value.caffeineMg)
            try insert([drink, meal], context: context) {
                context.insert(meal)
                context.insert(drink)
                drink.meal = meal
            }
        case .meal(let value):
            let meal = Meal(name: value.name, timestamp: value.time)
            let foods = value.foods.map {
                FoodItem(name: $0.name, weight: $0.weight, nutrition: $0.nutrition, timestamp: value.time)
            }
            try insert(foods + [meal], context: context) {
                context.insert(meal)
                for food in foods {
                    context.insert(food)
                    food.meal = meal
                }
            }
        case let .activity(kind, minutes, time):
            try ActivityRules.log(
                UsualActivity(kind: kind, minutes: minutes),
                day: MorningCheckInRules.yesterday(now(), calendar: calendar), start: time,
                context: context, now: now(), calendar: calendar, persist: save)
        case .stress(let level):
            try StressRules.setLevel(
                level, day: MorningCheckInRules.yesterday(now(), calendar: calendar), now: now(),
                context: context, calendar: calendar, persist: save)
        }
    }

    /// Saves new rows; if that fails they are removed again. No rollback: the context
    /// is shared with what else is being edited.
    private func insert(_ rows: [any PersistentModel], context: ModelContext,
                        _ add: () -> Void) throws {
        add()
        do {
            try save(context)
        } catch {
            for row in rows { context.delete(row) }
            throw error
        }
    }
}
