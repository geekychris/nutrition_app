import SwiftUI
import SwiftData

/// One day's stress level, tags and note. The model is only touched on Save.
struct StressEditorView: View {
    let request: WellbeingEditorRequest

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var level: Int?
    @State private var tags: Set<StressTag> = []
    @State private var note = ""
    /// Set while the pre-filled level is still only a suggestion.
    @State private var evidence = ""
    @State private var loaded = false
    @State private var errorMessage: String?

    private var day: Date {
        switch request {
        case .add(let day):
            return day
        case .edit(let entry):
            guard let entry = entry as? StressEntry else { return Date() }
            return StressRules.dayOf(entry, calendar: .current)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !evidence.isEmpty {
                    Section("Suggested from Apple Health") {
                        StressEvidenceView(evidence: evidence)
                    }
                }
                Section("Stress on \(day.formatted(date: .abbreviated, time: .omitted))") {
                    ForEach(1...5, id: \.self) { option in
                        row(StressRules.label(option), isSelected: level == option) {
                            level = option
                        }
                    }
                }
                Section("About (optional)") {
                    ForEach(StressTag.allCases) { tag in
                        row(tag.label, isSelected: tags.contains(tag)) {
                            tags.formSymmetricDifference([tag])
                        }
                    }
                }
                Section("Note (optional)") {
                    TextField("Note", text: $note, axis: .vertical)
                        .onChange(of: note) {
                            if note.count > StressRules.noteLimit {
                                note = String(note.prefix(StressRules.noteLimit))
                            }
                        }
                }
            }
            .navigationTitle("Stress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(level == nil)
                }
            }
            .alert("Could not save", isPresented: errorShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear(perform: load)
        }
    }

    private func row(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } })
    }

    /// Adding on a day that has an entry changes that entry, so it is filled in too.
    private func load() {
        guard !loaded else { return }
        loaded = true
        do {
            let rows = try StressRules.rows(on: day, store: WellbeingStore(context: modelContext))
            if let entry = StressRules.value(of: rows) {
                level = entry.level
                tags = Set(entry.tags)
                note = entry.note
                if entry.status == .suggested { evidence = entry.evidence }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        guard let level else { return }
        do {
            try StressRules.save(level: level, tags: Array(tags), note: note, day: day, context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
