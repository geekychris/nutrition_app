import SwiftUI

/// "How stressful was today?": one tap saves; tags and a note are optional.
struct StressCard: View {
    let context: WellbeingDayCardContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if case .stress(let prompt?) = context.content {
            Section(prompt.isYesterday ? "Stress · Yesterday" : "Stress") {
                Text(prompt.isYesterday ? "How stressful was yesterday?" : "How stressful was today?")
                levels(prompt)
                if prompt.level == nil, let suggested = prompt.suggestedLevel {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Suggested: \(StressRules.label(suggested)). Tap \(suggested) to confirm, or another level.")
                        StressEvidenceView(evidence: prompt.evidence)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let level = prompt.level {
                    Text(StressRules.label(level))
                        .foregroundStyle(.secondary)
                    tags(prompt)
                    if !prompt.note.isEmpty {
                        Text(prompt.note)
                    }
                    Button(prompt.note.isEmpty ? "Add a note" : "Edit note") {
                        context.edit(.add(day: prompt.day))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func levels(_ prompt: StressPrompt) -> some View {
        VStack(spacing: 4) {
            HStack {
                ForEach(1...5, id: \.self) { level in
                    let isSuggested = prompt.level == nil && prompt.suggestedLevel == level
                    selectable(prompt.level == level, isHighlighted: isSuggested) {
                        setLevel(level, prompt)
                    } label: {
                        Text("\(level)")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityLabel("Stress: \(StressRules.label(level))\(isSuggested ? ", suggested" : "")")
                }
            }
            // Five across leaves no room for larger digits: they would be clipped.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            HStack {
                Text(StressRules.label(1))
                Spacer()
                Text(StressRules.label(5))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private func tags(_ prompt: StressPrompt) -> some View {
        // Several columns cut the names short at accessibility text sizes.
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 90))]
        return LazyVGrid(columns: columns) {
            ForEach(StressTag.allCases) { tag in
                selectable(prompt.tags.contains(tag)) {
                    context.perform { model, _, now, persist in
                        guard StressRules.canAnswer(prompt.day, now: now, calendar: .current) else { return }
                        try StressRules.toggleTag(tag, day: prompt.day, context: model, persist: persist)
                    }
                } label: {
                    Text(tag.label)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
            }
        }
    }

    /// Writes the day the card asks about, which is not always the shown one. A card
    /// left open past its window writes nothing and goes away with the reload.
    private func setLevel(_ level: Int, _ prompt: StressPrompt) {
        context.perform { model, _, now, persist in
            guard StressRules.canAnswer(prompt.day, now: now, calendar: .current) else { return }
            try StressRules.setLevel(level, day: prompt.day, now: now, context: model, persist: persist)
        }
    }

    @ViewBuilder
    private func selectable(_ isSelected: Bool, isHighlighted: Bool = false, action: @escaping () -> Void,
                            @ViewBuilder label: () -> some View) -> some View {
        let button = Button(action: action, label: label)
        if isSelected {
            button
                .buttonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
        } else if isHighlighted {
            // Stands out, but is not an answer yet.
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
