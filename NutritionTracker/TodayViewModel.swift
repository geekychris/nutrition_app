import Foundation
import SwiftData
import Combine

/// One well-being entry as the Today screen shows it.
struct WellbeingItem: Identifiable {
    let id: PersistentIdentifier
    let kind: WellbeingKind
    let entry: any WellbeingEntry
    let time: Date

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
    case stress(StressPrompt?)
    case checkIns([CheckInPrompt])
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
    /// A night the morning check-in is showing, so it is not shown twice.
    enum ClaimedNight: Equatable {
        case offer, stored(PersistentIdentifier)
    }

    private let settings: WellbeingSettings
    private let registeredKinds: Set<WellbeingKind>
    private let withoutQuickAdd: Set<WellbeingKind>
    private let withoutEditor: Set<WellbeingKind>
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
    @Published var claimedNight: ClaimedNight?
    /// Goes up with every reload, whatever caused it.
    @Published private(set) var revision = 0

    init(settings: WellbeingSettings = .shared,
         registeredKinds: Set<WellbeingKind>,
         offers: [WellbeingKind: WellbeingOfferProvider] = [:],
         dayCards: [WellbeingKind: WellbeingDayCardProvider] = [:],
         withoutQuickAdd: Set<WellbeingKind> = [],
         withoutEditor: Set<WellbeingKind> = [],
         calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init,
         save: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.settings = settings
        self.registeredKinds = registeredKinds
        self.offerProviders = offers
        self.dayCardProviders = dayCards
        self.withoutQuickAdd = withoutQuickAdd
        self.withoutEditor = withoutEditor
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
        visible.filter { $0.entry.status == .suggested && !isClaimed($0) }
    }

    var confirmed: [WellbeingItem] {
        visible.filter { $0.entry.status == .confirmed }
    }

    /// Drafts shown as cards; "Confirm all" leaves them alone.
    var offers: [WellbeingItem] {
        offered.filter {
            settings.isEnabled($0.kind)
                && !($0.kind == .sleep && claimedNight == .offer && day == today)
        }
    }

    private func isClaimed(_ item: WellbeingItem) -> Bool {
        day == today && claimedNight == .stored(item.id)
    }

    var dayCards: [WellbeingDayCardItem] {
        loadedCards.filter { settings.isEnabled($0.kind) }
    }

    /// The shown day's entries of one kind, of every status.
    func items(of kind: WellbeingKind) -> [WellbeingItem] {
        items.filter { $0.kind == kind }
    }

    /// The manual night that confirming this suggested import would replace; nil for
    /// any other item.
    func replaced(by item: WellbeingItem) -> SleepEntry? {
        guard let sleep = item.entry as? SleepEntry else { return nil }
        return SleepRules.replaceable(by: sleep, among: items.compactMap { $0.entry as? SleepEntry },
                                      calendar: calendar)
    }

    /// Replacements are a choice between two nights, so "Confirm all" leaves them out.
    private var confirmable: [WellbeingItem] {
        suggestions.filter {
            // A bulk tap must not turn a guess about feelings into a record.
            replaced(by: $0) == nil && !($0.entry is StressEntry && $0.entry.source == .appleHealth)
        }
    }

    var showsConfirmAll: Bool { confirmable.count >= 2 }

    var quickAddKinds: [WellbeingKind] {
        WellbeingKind.allCases.filter {
            registeredKinds.contains($0) && !withoutQuickAdd.contains($0) && settings.isEnabled($0)
        }
    }

    func canEdit(_ kind: WellbeingKind) -> Bool {
        registeredKinds.contains(kind) && !withoutEditor.contains(kind)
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
        defer { revision += 1 }
        let store = WellbeingStore(context: context, calendar: calendar)
        let from = day
        let to = calendar.date(byAdding: .day, value: 1, to: from)!
        do {
            var loaded: [WellbeingItem] = []
            loaded += try store.sleep(on: from).map { WellbeingItem(kind: .sleep, entry: $0, time: $0.end) }
            loaded += try store.activities(on: from).map { WellbeingItem(kind: .activity, entry: $0, time: $0.start) }
            loaded += try SunlightRules.rows(on: from, store: store).map { WellbeingItem(kind: .sunlight, entry: $0, time: $0.day) }
            loaded += try StressRules.rows(on: from, store: store).map { WellbeingItem(kind: .stress, entry: $0, time: $0.day) }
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

    /// For a replacement, this also retires the manual night.
    func confirm(_ item: WellbeingItem) {
        guard let manual = replaced(by: item), let sleep = item.entry as? SleepEntry else {
            setStatus(.confirmed, of: [item])
            return
        }
        let undo = SleepRules.supersede([manual], with: sleep)
        setStatus(.confirmed, of: [item], onFailure: undo)
    }

    /// One tap on a rating: stores it and confirms.
    func confirm(_ item: WellbeingItem, quality: Int) {
        if offered.contains(where: { $0.id == item.id }) {
            accept(item, quality: quality)
        } else if let sleep = item.entry as? SleepEntry {
            let previous = sleep.quality
            sleep.quality = quality
            let undo = replaced(by: item).map { SleepRules.supersede([$0], with: sleep) }
            setStatus(.confirmed, of: [item]) {
                undo?()
                sleep.quality = previous
            }
        } else {
            confirm(item)
        }
    }

    /// Stores a draft. A second tap on the same card does nothing.
    func accept(_ offer: WellbeingItem, quality: Int? = nil) {
        guard let context, offered.contains(where: { $0.id == offer.id }) else { return }
        offered.removeAll { $0.id == offer.id }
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
        setStatus(.confirmed, of: confirmable)
    }

    /// An imported entry is kept as dismissed, so a later import cannot suggest it again.
    func delete(_ item: WellbeingItem) {
        guard item.entry.externalID.isEmpty else {
            dismiss(item)
            return
        }
        guard let context else { return }
        // Drop it first: a deleted model must not be read by the screen
        items.removeAll { $0.id == item.id }
        // A context of its own: a delete that fails to save cannot be undone, and
        // left pending in the shared one the next meal save would commit it.
        let scratch = ModelContext(context.container)
        scratch.autosaveEnabled = false
        scratch.delete(scratch.model(for: item.id))
        do {
            try save(scratch)
        } catch {
            errorMessage = "Could not delete the entry: \(error.localizedDescription)"
        }
        reload()
    }

    private func setStatus(_ status: EntryStatus, of targets: [WellbeingItem],
                           onFailure: () -> Void = {}) {
        guard let context else { return }
        let previous = targets.map { $0.entry.statusRaw }
        for item in targets {
            item.entry.status = status
        }
        do {
            try save(context)
        } catch {
            // No rollback: the context is shared with meals
            for (item, raw) in zip(targets, previous) {
                item.entry.statusRaw = raw
            }
            onFailure()
            errorMessage = "Could not save: \(error.localizedDescription)"
        }
        reload()
    }
}
