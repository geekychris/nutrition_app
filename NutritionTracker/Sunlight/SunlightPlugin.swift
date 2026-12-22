import SwiftUI

extension WellbeingPlugin {
    static var sunlight: WellbeingPlugin {
        WellbeingPlugin(
            kind: .sunlight,
            dayCard: { AnyView(SunlightCard(context: $0)) },
            editor: { AnyView(SunlightEditorView(request: $0)) })
    }
}
