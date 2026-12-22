import SwiftUI

/// What the Today screen asks an editor to do.
enum WellbeingEditorRequest {
    /// Create an entry dated on `day` (start of that day).
    case add(day: Date)
    /// Change an existing entry, suggested or confirmed.
    case edit(any WellbeingEntry)
}

/// What one kind of entry plugs into the Today screen.
///
/// To plug in a kind, append one `WellbeingPlugin` to `WellbeingRegistry.standard`;
/// `TodayView` needs no change. That gives the kind a quick-add button and lets
/// its entries be edited.
///
/// The `editor` is shown in a sheet and must:
/// - use the environment `modelContext`;
/// - not change the model before Save;
/// - on Save, set the status to `.confirmed` and save the context;
/// - on Cancel, change nothing;
/// - dismiss itself.
///
/// `card` replaces only the content of a suggestion card (icon and text); the
/// screen keeps the Confirm, Edit and Dismiss buttons.
struct WellbeingPlugin {
    let kind: WellbeingKind
    var card: ((any WellbeingEntry) -> AnyView)? = nil
    let editor: (WellbeingEditorRequest) -> AnyView
}

struct WellbeingRegistry {
    let plugins: [WellbeingPlugin]

    static let standard = WellbeingRegistry(plugins: [])

    subscript(kind: WellbeingKind) -> WellbeingPlugin? {
        plugins.first { $0.kind == kind }
    }

    var registeredKinds: Set<WellbeingKind> {
        Set(plugins.map(\.kind))
    }
}
