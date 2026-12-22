import SwiftUI

/// Icon and title of a quick-add button.
struct QuickAddLabel: View {
    let kind: WellbeingKind

    var body: some View {
        // Not a Label: a narrow button would break its title apart, and the row
        // would never learn that it has to stack.
        HStack {
            Image(systemName: kind.symbol)
                .accessibilityHidden(true)
            Text(kind.title)
                .lineLimit(1)
                .fixedSize()
        }
    }
}
