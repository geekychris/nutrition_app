import SwiftUI
import SwiftData

/// "Type it" on Today: a sentence becomes cards, each added or discarded by the user.
struct QuickEntrySection: View {
    @ObservedObject var model: QuickEntryModel
    let day: Date
    let unit: MeasurementUnit
    /// Called after an entry was saved.
    let added: () -> Void

    @Environment(\.modelContext) private var modelContext
    @FocusState private var isTyping: Bool

    var body: some View {
        Section("Type it") {
            TextField("e.g. slept badly, walked 30 minutes, coke at 4", text: $model.text, axis: .vertical)
                .lineLimit(1...5)
                .focused($isTyping)
                .accessibilityLabel("Describe your day")

            HStack {
                Button("Read") {
                    isTyping = false
                    Task { await model.submit(day: day, context: modelContext, unit: unit) }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .disabled(model.isParsing
                          || model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if model.isParsing {
                    ProgressView()
                        .accessibilityLabel("Reading")
                }
            }

            ForEach(model.drafts) { draft in
                card(draft)
            }

            if !model.notAdded.isEmpty {
                Text("Not added: \(model.notAdded.joined(separator: ", "))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func card(_ draft: QuickEntryDraft) -> some View {
        let date = draft.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let name = "\(draft.title), \(draft.detail), \(date)"
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.title)
                    .font(.headline)
                Text(draft.detail)
                Text(date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let problem = draft.problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .accessibilityElement(children: .combine)

            HStack {
                Button {
                    if model.confirm(draft, context: modelContext) { added() }
                } label: {
                    Text("Add").frame(minWidth: 44, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.problem != nil)
                .accessibilityLabel("Add \(name)")

                Button {
                    model.discard(draft)
                } label: {
                    Text("Discard").frame(minHeight: 30)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Discard \(name)")
            }
        }
        .padding(.vertical, 4)
    }
}
