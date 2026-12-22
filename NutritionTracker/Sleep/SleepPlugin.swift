import SwiftUI

extension WellbeingPlugin {
    static var sleep: WellbeingPlugin {
        WellbeingPlugin(
            kind: .sleep,
            card: { AnyView(SleepCard(context: $0)) },
            offer: SleepRules.offer,
            editor: { AnyView(SleepEditorView(request: $0)) })
    }
}
