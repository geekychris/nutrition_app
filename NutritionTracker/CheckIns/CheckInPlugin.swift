import SwiftUI

extension WellbeingPlugin {
    /// Body measurements: only the periodic check-in card, no quick add and no editor.
    static var body: WellbeingPlugin {
        WellbeingPlugin(
            kind: .body,
            dayCardData: CheckInRules.dayCard(settings: .shared),
            dayCard: { AnyView(CheckInCard(context: $0)) },
            quickAdd: false)
    }
}
