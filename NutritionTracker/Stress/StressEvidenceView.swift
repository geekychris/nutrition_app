import SwiftUI

/// What a stress suggestion rests on, one line each.
struct StressEvidenceView: View {
    let evidence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(evidence.split(separator: "\n").map(String.init), id: \.self) { line in
                Text(line)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// The content of a stress suggestion on Today; the screen adds the buttons.
struct StressSuggestionCard: View {
    let context: WellbeingCardContext

    var body: some View {
        if let entry = context.entry as? StressEntry {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: WellbeingKind.stress.symbol)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WellbeingKind.stress.title)
                        .font(.headline)
                    Text("Suggested: \(StressRules.label(entry.level)) (\(entry.level) of 5)")
                    StressEvidenceView(evidence: entry.evidence)
                    if !entry.sourceName.isEmpty {
                        Text("From \(entry.sourceName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
