import SwiftUI

/// Five faces for the user's own rating, 1-5.
struct SleepQualityPicker: View {
    let selection: Int?
    let onPick: (Int) -> Void

    private static let faces: [(value: Int, emoji: String, name: String)] = [
        (1, "😫", "very poor"), (2, "🙁", "poor"), (3, "😐", "fair"), (4, "🙂", "good"), (5, "😄", "very good")
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.faces, id: \.value) { face in
                Button {
                    onPick(face.value)
                } label: {
                    Text(face.emoji)
                        .font(.title)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .frame(minWidth: 44)
                        .background(selection == face.value ? Color.accentColor.opacity(0.25) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                // A plain button in a List row would take the whole row's taps.
                .buttonStyle(.borderless)
                .accessibilityLabel("Quality \(face.value) of 5, \(face.name)")
                .accessibilityAddTraits(selection == face.value ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Content of the Today screen's sleep card; the screen adds Confirm and the other buttons.
struct SleepCard: View {
    let context: WellbeingCardContext

    var body: some View {
        if let sleep = context.entry as? SleepEntry {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: WellbeingKind.sleep.symbol)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WellbeingKind.sleep.title)
                            .font(.headline)
                        if let manual = context.replaces as? SleepEntry {
                            Text(SleepRules.replaceText(sleep, replacing: manual))
                            if !sleep.sourceName.isEmpty {
                                Text("From \(sleep.sourceName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(SleepRules.cardText(sleep))
                        }
                    }
                }
                .accessibilityElement(children: .combine)

                // A rating tap confirms, which must not replace a night unasked.
                if context.replaces == nil {
                    Text("How well did you sleep?")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    SleepQualityPicker(selection: sleep.quality, onPick: context.confirmWithQuality)
                }
            }
        }
    }
}
