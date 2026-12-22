import SwiftUI
import SwiftData

/// Adds or changes one activity. The model is only touched on Save.
struct ActivityEditorView: View {
    let request: WellbeingEditorRequest

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var kind = ActivityKind.walk
    @State private var start = Date()
    @State private var duration = "30"
    @State private var intensity: Int?
    @State private var note = ""
    @State private var loaded = false
    @State private var errorMessage: String?

    private var existing: ActivityEntry? {
        if case .edit(let entry) = request { return entry as? ActivityEntry }
        return nil
    }

    private var problem: ActivityValidationError? {
        ActivityRules.validate(start: start, durationText: duration, intensity: intensity, now: Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Activity", selection: $kind) {
                        ForEach(ActivityKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue.capitalized).tag(kind)
                        }
                    }
                    DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    HStack {
                        Text("Duration")
                        TextField("Minutes", text: $duration)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Duration in minutes")
                        Text("min")
                            .accessibilityHidden(true)
                    }
                    if let problem {
                        Text(problem.message)
                            .foregroundStyle(.red)
                    }
                }

                Section("Intensity (optional)") {
                    Picker("Intensity", selection: $intensity) {
                        Text("None").tag(Int?.none)
                        ForEach(1...3, id: \.self) { level in
                            Text("\(level)").tag(Int?.some(level))
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Note") {
                    TextField("Optional note", text: $note, axis: .vertical)
                }
            }
            .navigationTitle(existing == nil ? "Add activity" : "Edit activity")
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
            // Without the history, noon or just now is a fine start.
            let entries = (try? modelContext.fetch(FetchDescriptor<ActivityEntry>())) ?? []
            start = ActivityRules.startTime(for: kind, minutes: 30, day: day, history: entries,
                                            now: Date(), calendar: .current)
        case .edit:
            guard let entry = existing else { return }
            kind = entry.kind
            start = entry.start
            duration = "\(entry.durationMinutes)"
            intensity = entry.intensity
            note = entry.note
        }
    }

    private func save() {
        guard let minutes = ActivityRules.minutes(from: duration) else { return }
        do {
            try ActivityRules.save(editing: existing, kind: kind, start: start, minutes: minutes,
                                   intensity: intensity, note: note, context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
