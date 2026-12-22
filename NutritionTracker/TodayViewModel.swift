import Foundation
import SwiftData
import Combine

/// One well-being entry as the Today screen shows it.
struct WellbeingItem: Identifiable {
    let id: PersistentIdentifier
    let kind: WellbeingKind
    let entry: any WellbeingEntry
    let time: Date
    /// The logged night that confirming this suggestion would replace.
    var replaces: SleepEntry?

    init(kind: WellbeingKind, entry: any WellbeingEntry, time: Date) {
        self.id = entry.persistentModelID
        self.kind = kind
        self.entry = entry
        self.time = time
    }
}

/// A kind's unsaved draft for a day that has no entry; nil for none. The result
/// must not be inserted: nothing is stored until the user accepts it.
typealias WellbeingOfferProvider =
    (_ day: Date, _ store: WellbeingStore, _ now: Date) throws -> (any WellbeingEntry)?

/// What a kind's card for the shown day is drawn from.
enum WellbeingDayCard: Equatable {
    /// The day's entries are all it needs.
    case entries
    case usualActivities([UsualActivity])
}

typealias WellbeingDayCardProvider =
    (_ day: Date, _ store: WellbeingStore, _ now: Date) throws -> WellbeingDayCard

/// A change a card makes: to the screen's context, for the shown day, saving with `persist`.
typealias WellbeingAction = (_ context: ModelContext, _ day: Date, _ now: Date,
                             _ persist: (ModelContext) throws -> Void) throws -> Void

struct WellbeingDayCardItem: Identifiable {
    let kind: WellbeingKind
    let card: WellbeingDayCard

    var id: WellbeingKind { kind }
}

/// State and actions of the Today screen. Meals are only ever read.
@MainActor
final class TodayViewModel: ObservableObject {
    private let settings: WellbeingSettings
    private let registeredKinds: Set<WellbeingKind>
    private let offerProviders: [WellbeingKind: WellbeingOfferProvider]
    private let dayCardProviders: [WellbeingKind: WellbeingDayCardProvider]
    private let calendar: Calendar
    private let now: () -> Date
    private let save: (ModelContext) throws -> Void
    private var context: ModelContext?

    /// The past day being looked at; nil follows today, also across midnight.
    private var pinnedDay: Date?

    /// Every entry of the day, of any status and kind.
    @Published private var items: [WellbeingItem] = []
    /// Drafts for the day, not stored.
    @Published private var offered: [WellbeingItem] = []
    @Published private var loadedCards: [WellbeingDayCardItem] = []
    /// Nil when the day has no meals.
    @Published private(set) var mealTotal: NutritionInfo?
    @Published private(set) var mealCount = 0
    @Published var errorMessage: String?

    init(settings: WellbeingSettings = .shared,
         registeredKinds: Set<WellbeingKind>,
         offers: [WellbeingKind: WellbeingOfferProvider] = [:],
         dayCards: [WellbeingKind: WellbeingDayCardProvider] = [:],
         calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init,
         save: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.settings = settings
        self.registeredKinds = registeredKinds
        self.offerProviders = offers
        self.dayCardProviders = dayCards
        self.calendar = calendar
        self.now = now
        self.save = save
    }

    // MARK: - Day

    private var today: Date { calendar.startOfDay(for: now()) }

    var day: Date { pinnedDay ?? today }

    var canGoForward: Bool { day < today }

    func goToPreviousDay() {
        pinnedDay = calendar.date(byAdding: .day, value: -1, to: day)
        reload()
    }

    func goToNextDay() {
        guard canGoForward, let next = calendar.date(byAdding: .day, value: 1, to: day) else { return }
        pinnedDay = next < today ? next : nil
        reload()
    }

    // MARK: - Lists

    private var visible: [WellbeingItem] {
        items.filter { settings.isEnabled($0.kind) }
    }

    var suggestions: [WellbeingItem] {
        visible.filter { $0.entry.status == .suggested }
    }

    var confirmed: [WellbeingItem] {
        visible.filter { $0.entry.status == .confirmed }
    }

    /// Drafts shown as cards; "Confirm all" leaves them alone.
    var offers: [WellbeingItem] {
        offered.filter { settings.isEnabled($0.kind) }
    }

    var dayCards: [WellbeingDayCardItem] {
        loadedCards.filter { settings.isEnabled($0.kind) }
    }

    /// The shown day's entries of one kind, of every status.
    func items(of kind: WellbeingKind) -> [WellbeingItem] {
        items.filter { $0.kind == kind }
    }

    /// Replacing a logged night is chosen card by card.
    private var bulkConfirmable: [WellbeingItem] {
        suggestions.filter { $0.replaces == nil }
    }

    var showsConfirmAll: Bool { bulkConfirmable.count >= 2 }

    var quickAddKinds: [WellbeingKind] {
        WellbeingKind.allCases.filter { registeredKinds.contains($0) && settings.isEnabled($0) }
    }

    func canEdit(_ kind: WellbeingKind) -> Bool {
        registeredKinds.contains(kind)
    }

    var isEmpty: Bool {
        suggestions.isEmpty && offers.isEmpty && confirmed.isEmpty && mealTotal == nil
    }

    // MARK: - Loading

    func reload(context: ModelContext) {
        self.context = context
        reload()
    }

    private func reload() {
        guard let context else { return }
        let store = WellbeingStore(context: context, calendar: calendar)
        let from = day
        let to = calendar.date(byAdding: .day, value: 1, to: from)!
        do {
            var loaded: [WellbeingItem] = []
            let sleeps = try store.sleep(on: from)
            loaded += sleeps.map {
                var item = WellbeingItem(kind: .sleep, entry: $0, time: $0.end)
                item.replaces = SleepRules.usualNight(replacedBy: $0, among: sleeps, calendar: calendar)
                return item
            }
            loaded += try store.activities(on: from).map { WellbeingItem(kind: .activity, entry: $0, time: $0.start) }
            loaded += try SunlightRules.rows(on: from, store: store).map { WellbeingItem(kind: .sunlight, entry: $0, time: $0.day) }
            loaded += try store.stress(on: from).map { WellbeingItem(kind: .stress, entry: $0, time: $0.day) }
            loaded += try store.measurements(on: from).map { WellbeingItem(kind: .body, entry: $0, time: $0.timestamp) }

            let meals = try context.fetch(FetchDescriptor<Meal>(
                predicate: #Predicate { $0.timestamp >= from && $0.timestamp < to }))

            let order = WellbeingKind.allCases
            offered = try order.filter(registeredKinds.contains).compactMap { kind in
                try offerProviders[kind]?(from, store, now()).map {
                    WellbeingItem(kind: kind, entry: $0, time: from)
                }
            }
            loadedCards = try order.filter(registeredKinds.contains).compactMap { kind in
                try dayCardProviders[kind].map {
                    WellbeingDayCardItem(kind: kind, card: try $0(from, store, now()))
                }
            }
            items = loaded.sorted {
                (order.firstIndex(of: $0.kind)!, $0.time) < (order.firstIndex(of: $1.kind)!, $1.time)
            }
            mealCount = meals.count
            mealTotal = meals.isEmpty ? nil : meals.reduce(NutritionInfo.zero) { $0 + $1.totalNutrition }
        } catch {
            // Never leave another day's entries under this day's title
            items = []
            offered = []
            loadedCards = []
            mealCount = 0
            mealTotal = nil
            errorMessage = "Could not load this day: \(error.localizedDescription)"
        }
    }

    // MARK: - Actions

    /// Runs a card's change and reloads. The action must leave nothing pending if it fails.
    func perform(_ action: WellbeingAction) {
        guard let context else { return }
        do {
            try action(context, day, now(), save)
        } catch {
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
        reload()
    }

    func confirm(_ item: WellbeingItem) {
        setStatus(.confirmed, of: [item])
    }

    /// One tap on a rating: stores it and confirms.
    func confirm(_ item: WellbeingItem, quality: Int) {
        if offered.contains(where: { $0.id == item.id }) {
            accept(item, quality: quality)
        } else if let sleep = item.entry as? SleepEntry {
            let previous = sleep.quality
            sleep.quality = quality
            setStatus(.confirmed, of: [item]) { sleep.quality = previous }
        } else {
            confirm(item)
        }
    }

    /// Stores a draft. A second tap on the same card does nothing.
    func accept(_ offer: WellbeingItem, quality: Int? = nil) {
        guard let context, offered.contains(where: { $0.id == offer.id }) else { return }
        offered.removeAll { $0.id == offer.id }
        // An import may have filled the day since the draft was made.
        let store = WellbeingStore(context: context, calendar: calendar)
        if let provider = offerProviders[offer.kind],
           case .some(.none) = try? provider(offer.time, store, now()) {
            reload()
            return
        }
        (offer.entry as? SleepEntry)?.quality = quality
        context.insert(offer.entry)
        do {
            try save(context)
        } catch {
            context.delete(offer.entry)
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
        reload()
    }

    func dismiss(_ item: WellbeingItem) {
        setStatus(.dismissed, of: [item])
    }

    /// Confirms what is on screen only: hidden kinds and other days stay as they are.
    func confirmAll() {
        setStatus(.confirmed, of: bulkConfirmable)
    }

    /// An imported entry is kept as dismissed, so a later import cannot suggest it again.
    func delete(_ item: WellbeingItem) {
        guard item.entry.externalID.isEmpty else {
            dismiss(item)
            return
        }
        guard let context else { return }
        let sleepID = (item.entry as? SleepEntry)?.id
        // Drop it first: a deleted model must not be read by the screen
        items.removeAll { $0.id == item.id }
        // A context of its own: a delete that fails to save cannot be undone, and
        // left pending in the shared one the next meal save would commit it.
        let scratch = ModelContext(context.container)
        scratch.autosaveEnabled = false
        scratch.delete(scratch.model(for: item.id))
        do {
            try save(scratch)
            if let sleepID { restoreNights(retiredBy: sleepID, context: context) }
        } catch {
            errorMessage = "Could not delete the entry: \(error.localizedDescription)"
        }
        reload()
    }

    /// Nights a deleted entry had taken the place of come back.
    private func restoreNights(retiredBy id: UUID, context: ModelContext) {
        var undo: () -> Void = {}
        do {
            let all = try context.fetch(FetchDescriptor<SleepEntry>())
            undo = SleepRules.release(retiredBy: id, among: all, calendar: calendar)
            try save(context)
        } catch {
            undo()
            errorMessage = "Could not restore the replaced night: \(error.localizedDescription)"
        }
    }

    private func setStatus(_ status: EntryStatus, of targets: [WellbeingItem],
                           onFailure: () -> Void = {}) {
        guard let context else { return }
        let previous = targets.map { $0.entry.statusRaw }
        // Confirming a replacement retires the night it replaces, in the same save.
        var undo: [() -> Void] = []
        for item in targets {
            item.entry.status = status
            guard status == .confirmed, let old = item.replaces,
                  let new = item.entry as? SleepEntry else { continue }
            let before = (quality: new.quality, note: new.note, status: old.statusRaw)
            SleepRules.carryOver(from: [old], to: new)
            old.status = .dismissed
            undo.append {
                new.quality = before.quality
                new.note = before.note
                old.statusRaw = before.status
            }
        }
        do {
            try save(context)
        } catch {
            // No rollback: the context is shared with meals
            for (item, raw) in zip(targets, previous) {
                item.entry.statusRaw = raw
            }
            undo.forEach { $0() }
            onFailure()
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
        reload()
    }
}
