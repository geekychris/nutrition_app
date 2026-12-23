import SwiftUI

/// What the Today screen asks an editor to do.
enum WellbeingEditorRequest {
    /// Create an entry dated on `day` (start of that day).
    case add(day: Date)
    /// Change an existing entry, suggested or confirmed.
    case edit(any WellbeingEntry)
}

/// What a plugin's card is given.
struct WellbeingCardContext {
    let entry: any WellbeingEntry
    /// Rates the entry (1-5) and confirms it.
    let confirmWithQuality: (Int) -> Void
    /// The stored entry that confirming this one would replace.
    var replaces: (any WellbeingEntry)? = nil
}

/// What a plugin's card for the shown day is given.
struct WellbeingDayCardContext {
    let day: Date
    let content: WellbeingDayCard
    /// This kind's entries on `day`, of every status.
    let items: [WellbeingItem]
    let perform: (WellbeingAction) -> Void
    let edit: (WellbeingEditorRequest) -> Void
    let delete: (WellbeingItem) -> Void
}

/// What one kind of entry plugs into the Today screen.
///
/// To plug in a kind, append one `WellbeingPlugin` to `WellbeingRegistry.standard`;
/// `TodayView` needs no change. That gives the kind a quick-add button (unless
/// `quickAdd` is false) and, if it has an editor, lets its entries be edited. A
/// plugin without an editor shows no Edit button and must set `quickAdd` to false.
///
/// The `editor` is shown in a sheet and must:
/// - use the environment `modelContext`;
/// - not change the model before Save;
/// - on Save, set the status to `.confirmed` and save the context;
/// - on Cancel, change nothing;
/// - dismiss itself.
///
/// `card` replaces only the content of a suggestion card (icon and text); the
/// screen keeps the Confirm, Edit and Dismiss buttons. A custom card handles its
/// own accessibility, and any button in it needs `.buttonStyle(.borderless)` or
/// `.bordered` because it sits in a List row.
///
/// `offer` returns an entry that is not inserted, for a day without one. It is
/// shown as a card with Confirm and "Adjust" (which opens the editor with
/// `.add(day:)`), never Dismiss, and nothing is stored until it is accepted.
///
/// `dayCard` is a card shown for the day whether or not it has entries, for logging
/// in one tap. It returns the list's sections itself, or nothing. Its changes go
/// through `perform`. `dayCardData` loads what it needs besides the day's entries.
struct WellbeingPlugin {
    let kind: WellbeingKind
    var card: ((WellbeingCardContext) -> AnyView)? = nil
    var offer: WellbeingOfferProvider? = nil
    var dayCardData: WellbeingDayCardProvider? = nil
    var dayCard: ((WellbeingDayCardContext) -> AnyView)? = nil
    var quickAdd = true
    var editor: ((WellbeingEditorRequest) -> AnyView)? = nil
}

struct WellbeingRegistry {
    let plugins: [WellbeingPlugin]

    static let standard = WellbeingRegistry(plugins: [.sleep, .activity, .sunlight, .stress, .body])

    subscript(kind: WellbeingKind) -> WellbeingPlugin? {
        plugins.first { $0.kind == kind }
    }

    var offers: [WellbeingKind: WellbeingOfferProvider] {
        Dictionary(uniqueKeysWithValues: plugins.compactMap { plugin in
            plugin.offer.map { (plugin.kind, $0) }
        })
    }

    /// One for every plugin with a day card.
    var dayCards: [WellbeingKind: WellbeingDayCardProvider] {
        Dictionary(uniqueKeysWithValues: plugins.compactMap { plugin in
            guard plugin.dayCard != nil else { return nil }
            let provider: WellbeingDayCardProvider = plugin.dayCardData ?? { _, _, _ in .entries }
            return (plugin.kind, provider)
        })
    }

    var withoutQuickAdd: Set<WellbeingKind> {
        Set(plugins.filter { !$0.quickAdd }.map(\.kind))
    }

    var withoutEditor: Set<WellbeingKind> {
        Set(plugins.filter { $0.editor == nil }.map(\.kind))
    }

    var registeredKinds: Set<WellbeingKind> {
        Set(plugins.map(\.kind))
    }
}
