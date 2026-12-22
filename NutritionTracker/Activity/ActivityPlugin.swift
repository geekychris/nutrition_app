import SwiftUI

extension WellbeingPlugin {
    static var activity: WellbeingPlugin {
        WellbeingPlugin(
            kind: .activity,
            dayCardData: ActivityRules.dayCard,
            dayCard: { AnyView(ActivityCard(context: $0)) },
            editor: { AnyView(ActivityEditorView(request: $0)) })
    }
}
