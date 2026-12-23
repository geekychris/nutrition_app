#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

private struct ScenarioDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ScenarioLabView: View {
    @EnvironmentObject private var session: ScenarioSession
    @State private var builtIns: [Scenario] = []
    @State private var importing = false
    @State private var exporting = false
    @State private var document: ScenarioDocument?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("Scenario", selection: selection) {
                    if let draft = session.draft, !builtIns.contains(where: { $0.id == draft.base.id }) {
                        Text(draft.base.name).tag(draft.base.id)
                    }
                    ForEach(builtIns) { scenario in
                        Text(scenario.name).tag(scenario.id)
                    }
                }
                Button("Import JSON") { importing = true }
                    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                        importScenario(result)
                    }
            } footer: {
                Text("Test data is kept in memory only. Your own data is not touched.")
            }

            if let draft = Binding($session.draft) {
                settings(draft)
            }
            if let loaded = session.loaded {
                answerKey(loaded)
            }
        }
        .navigationTitle("Scenario Lab")
        .onAppear(perform: loadBuiltIns)
        .alert("Scenario Lab", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func settings(_ draft: Binding<ScenarioDraft>) -> some View {
        Section("Settings") {
            slider("Days", value: Binding(
                get: { Double(draft.wrappedValue.base.days) },
                set: { draft.wrappedValue.base.days = Int($0.rounded()) }
            ), in: 6...365, step: 1, shown: "\(draft.wrappedValue.base.days)")
            slider("Effect size", value: draft.effectMultiplier, in: 0...2, step: 0.1,
                   shown: String(format: "×%.1f", draft.wrappedValue.effectMultiplier))
            slider("Noise", value: draft.noiseMultiplier, in: 0...3, step: 0.1,
                   shown: String(format: "×%.1f", draft.wrappedValue.noiseMultiplier))
            slider("Missing data", value: draft.base.missingShare, in: 0...0.9, step: 0.05,
                   shown: "\(Int((draft.wrappedValue.base.missingShare * 100).rounded()))%")
            LabeledContent("Seed") {
                TextField("Seed", value: draft.base.seed, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Button("Load scenario", action: load)
            Button("Export JSON", action: export)
                .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                              defaultFilename: "\(draft.wrappedValue.base.id).scenario") { result in
                    if case .failure(let error) = result {
                        errorMessage = error.localizedDescription
                    }
                }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                        step: Double, shown: String) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: shown)
            Slider(value: value, in: range, step: step) {
                Text(title)
            }
        }
    }

    @ViewBuilder
    private func answerKey(_ loaded: LoadedScenario) -> some View {
        Section("Answer key: \(loaded.scenario.name)") {
            Text(loaded.answerKey.expectation.text)
            if loaded.answerKey.effects.isEmpty {
                Text("No planted effects")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(loaded.answerKey.effects.enumerated()), id: \.offset) { _, effect in
                Text("\(effect.factor.rawValue) → \(effect.outcome.rawValue): "
                     + String(format: "%+.1f (noise %.1f)", effect.delta, effect.noise))
                    .font(.callout)
            }
            LabeledContent("Stress suggestion today",
                           value: loaded.stressSuggestion?.evidence
                               ?? "None (fewer than 7 days of HRV, or no signal)")
        }
        Section("Records") {
            LabeledContent("Meals", value: "\(loaded.counts.meals)")
            LabeledContent("Foods", value: "\(loaded.counts.foods)")
            LabeledContent("Drinks", value: "\(loaded.counts.drinks)")
            LabeledContent("Sleep", value: "\(loaded.counts.sleeps)")
            LabeledContent("Activity", value: "\(loaded.counts.activities)")
            LabeledContent("Sunlight", value: "\(loaded.counts.sunlight)")
            LabeledContent("Stress", value: "\(loaded.counts.stress)")
            LabeledContent("Weight and blood pressure", value: "\(loaded.counts.measurements)")
        }
    }

    private var selection: Binding<String> {
        Binding(
            get: { session.draft?.base.id ?? "" },
            set: { id in
                if let scenario = builtIns.first(where: { $0.id == id }) {
                    session.draft = ScenarioDraft(base: scenario)
                }
            })
    }

    private var showingError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func loadBuiltIns() {
        do {
            builtIns = try ScenarioCatalog.load(from: .main)
        } catch {
            errorMessage = error.localizedDescription
        }
        if session.draft == nil, let first = builtIns.first {
            session.draft = ScenarioDraft(base: first)
        }
    }

    private func load() {
        guard let scenario = session.draft?.scenario else { return }
        do {
            try session.load(scenario, endDay: LocalDay(Date(), timeZone: .current),
                             timeZone: .current, calendar: .current)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func export() {
        guard let scenario = session.draft?.scenario else { return }
        do {
            try scenario.validate()
            document = ScenarioDocument(data: try scenario.encoded())
            exporting = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importScenario(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Checked before reading, so a huge file is never loaded into memory.
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Scenario.maxImportBytes else {
                throw ScenarioError(message: "The file is larger than 1 MB.")
            }
            session.draft = ScenarioDraft(base: try Scenario.decode(Data(contentsOf: url)))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#endif
