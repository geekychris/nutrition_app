import SwiftUI
import SwiftData

/// Adds or changes one night. The model is only touched on Save.
struct SleepEditorView: View {
    let request: WellbeingEditorRequest

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var start = Date()
    @State private var end = Date()
    @State private var quality: Int?
    @State private var note = ""
    @State private var loaded = false
    @State private var errorMessage: String?

    private var existing: SleepEntry? {
        if case .edit(let entry) = request { return entry as? SleepEntry }
        return nil
    }

    private var problem: SleepValidationError? {
        SleepRules.validate(start: start, end: end, quality: quality)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Bedtime", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("Wake time", selection: $end, displayedComponents: [.date, .hourAndMinute])
                    if let problem {
                        Text(problem.message)
                            .foregroundStyle(.red)
                    }
                }

                Section("Quality (optional)") {
                    // Tapping the selected face again clears the rating.
                    SleepQualityPicker(selection: quality) { quality = quality == $0 ? nil : $0 }
                }

                Section("Note") {
                    TextField("Optional note", text: $note, axis: .vertical)
                }
            }
            .navigationTitle(existing == nil ? "Add sleep" : "Edit sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(problem != nil)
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

    private var errorShown: Binding<Bool> {
        Binding(get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch request {
        case .add(let day):
            // Without the history the usual 11 pm to 7 am is a fine start.
            let entries = (try? modelContext.fetch(FetchDescriptor<SleepEntry>())) ?? []
            let times = SleepRules.usualTimes(from: entries, calendar: .current)
            (start, end) = SleepRules.interval(for: times, wakeDay: day, calendar: .current)
        case .edit:
            guard let entry = existing else { return }
            start = entry.start
            end = entry.end
            quality = entry.quality
            note = entry.note
        }
    }

    private func save() {
        do {
            try SleepRules.save(editing: existing, start: start, end: end, quality: quality,
                                note: note, context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
