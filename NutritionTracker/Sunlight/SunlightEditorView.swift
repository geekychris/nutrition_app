import SwiftUI
import SwiftData

/// Sets one day's sunlight. The model is only touched on Save.
struct SunlightEditorView: View {
    let request: WellbeingEditorRequest

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var choice: SunlightChoice?
    @State private var loaded = false
    @State private var errorMessage: String?

    private var existing: SunlightEntry? {
        if case .edit(let entry) = request { return entry as? SunlightEntry }
        return nil
    }

    private var day: Date {
        switch request {
        case .add(let day):
            return day
        case .edit:
            guard let entry = existing else { return Date() }
            return HealthMapping.sunlightDay(externalID: entry.externalID, stored: entry.day,
                                             calendar: .current)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Time in daylight, \(day.formatted(date: .abbreviated, time: .omitted))") {
                    ForEach(SunlightChoice.allCases) { option in
                        Button {
                            choice = option
                        } label: {
                            HStack {
                                Text(option.label)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if choice == option {
                                    Image(systemName: "checkmark")
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(choice == option ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Sunlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(choice == nil)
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
        // A measured total is not one of the choices, even when the numbers agree.
        if let entry = existing, entry.source == .manual {
            choice = SunlightChoice(rawValue: entry.minutes)
        }
    }

    private func save() {
        guard let choice else { return }
        do {
            try SunlightRules.set(choice.rawValue, day: day, context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
