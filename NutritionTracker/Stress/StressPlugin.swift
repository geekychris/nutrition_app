import SwiftUI

extension WellbeingPlugin {
    static var stress: WellbeingPlugin {
        WellbeingPlugin(
            kind: .stress,
            card: { AnyView(StressSuggestionCard(context: $0)) },
            dayCardData: StressRules.dayCard,
            dayCard: { AnyView(StressCard(context: $0)) },
            // Quick add would let any past day be filled in.
            quickAdd: false,
            editor: { AnyView(StressEditorView(request: $0)) })
    }
}
