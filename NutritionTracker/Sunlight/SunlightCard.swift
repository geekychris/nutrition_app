import SwiftUI

/// The day's one sunlight value: the imported total, or four chips.
struct SunlightCard: View {
    let context: WellbeingDayCardContext

    private var item: WellbeingItem? {
        let entries = context.items.compactMap { $0.entry as? SunlightEntry }
        guard let value = SunlightRules.value(of: entries) else { return nil }
        return context.items.first { $0.entry === value }
    }

    var body: some View {
        let item = item
        let entry = item?.entry as? SunlightEntry
        // An imported total still waiting is among the screen's suggestions.
        if entry?.status != .suggested {
            Section("Sunlight") {
                if let item, let entry {
                    valueRow(item, entry)
                } else {
                    Label("Not logged", systemImage: WellbeingKind.sunlight.symbol)
                        .foregroundStyle(.secondary)
                }
                if entry?.source != .appleHealth {
                    chips(selected: entry.flatMap { SunlightChoice(rawValue: $0.minutes) })
                }
            }
        }
    }

    private func valueRow(_ item: WellbeingItem, _ entry: SunlightEntry) -> some View {
        let isManual = entry.source == .manual
        let text = SunlightRules.text(minutes: entry.minutes, isManual: isManual)
        return Button {
            context.edit(.edit(entry))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: WellbeingKind.sunlight.symbol)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                    if !isManual {
                        Text("From Apple Health")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("Edit")
                    .foregroundStyle(.tint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit Sunlight, \(text)\(isManual ? "" : ", from Apple Health")")
        .swipeActions {
            Button(role: .destructive) {
                context.delete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func chips(selected: SunlightChoice?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                ForEach(SunlightChoice.allCases) { chip($0, selected: selected) }
            }
            Grid {
                GridRow {
                    chip(.none, selected: selected)
                    chip(.about15, selected: selected)
                }
                GridRow {
                    chip(.about30, selected: selected)
                    chip(.hourOrMore, selected: selected)
                }
            }
            VStack(alignment: .leading) {
                ForEach(SunlightChoice.allCases) { chip($0, selected: selected) }
            }
        }
    }

    @ViewBuilder
    private func chip(_ choice: SunlightChoice, selected: SunlightChoice?) -> some View {
        let button = Button {
            context.perform { model, day, _, persist in
                try SunlightRules.set(choice.rawValue, day: day, context: model, persist: persist)
            }
        } label: {
            Text(choice.label)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Sunlight: \(choice.label)")

        if choice == selected {
            button
                .buttonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
