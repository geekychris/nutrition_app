import SwiftUI
import SwiftData
import CoreData

/// What has tended to go with better and worse nights over the last weeks.
struct InsightsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var wellbeingSettings = WellbeingSettings.shared
    @ObservedObject private var settings = SettingsManager.shared
    @State private var periodDays = 30
    @State private var report: InsightReport?
    @State private var errorMessage: String?
    @State private var refreshes = 0

    private let text = InsightText()

    private struct Request: Hashable {
        let periodDays: Int
        let refreshes: Int
        let disabled: Set<WellbeingKind>
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: $periodDays) {
                        Text("Last 30 days").tag(30)
                        Text("Last 90 days").tag(90)
                    }
                    .pickerStyle(.segmented)
                }

                if let errorMessage {
                    Text(errorMessage)
                } else if let report, report.periodDays == periodDays {
                    content(report)
                } else {
                    ProgressView("Looking back…")
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Insights")
        }
        // Reading the whole store is not free: only when shown again or when data arrives,
        // not on every tick of SyncMonitor.
        .onAppear { refreshes += 1 }
        .onChange(of: scenePhase) {
            if scenePhase == .active { refreshes += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)) { _ in
            refreshes += 1
        }
        .task(id: Request(periodDays: periodDays, refreshes: refreshes, disabled: wellbeingSettings.disabled)) {
            await reload()
        }
    }

    @ViewBuilder
    private func content(_ report: InsightReport) -> some View {
        WeeklySummarySection(report: report, aiEnabled: settings.aiFeaturesEnabled)

        if let status = text.status(report) {
            Section {
                Text(status)
                    .font(.headline)
            }
        }

        ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(text.title(finding))
                        .font(.headline)
                    Text(text.detail(finding))
                }
                .accessibilityElement(children: .combine)
            }
        }

        Section("What is logged") {
            ForEach(text.coverage(report), id: \.self) { Text($0) }
        }

        Section {
            Text(InsightText.footer)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func reload() async {
        // The container of this context, so the screen follows whichever data is shown.
        let container = modelContext.container
        let disabled = wellbeingSettings.disabled
        let periodDays = periodDays
        let calendar = Calendar.current
        let today = Date()
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let input = try InsightLoader.load(container: container, disabled: disabled, calendar: calendar)
                let days = InsightDays.build(input, calendar: calendar)
                return InsightEngine.analyse(days, periodDays: periodDays, today: today, calendar: calendar)
            }.value
            // A newer request has replaced this one.
            guard !Task.isCancelled else { return }
            report = result
            errorMessage = nil
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "Could not read your data: \(error.localizedDescription)"
        }
    }
}

/// The findings below in a few sentences. The template shows at once; a model's wording
/// replaces it only if it passes `SummaryCheck`.
private struct WeeklySummarySection: View {
    let report: InsightReport
    let aiEnabled: Bool

    /// What was worded, so that it is never shown for another report.
    private struct Key: Hashable {
        let facts: String
        let template: String
        let aiEnabled: Bool
    }

    @State private var worded: (key: Key, text: String)?

    var body: some View {
        let request = TemplateAI.request(for: report)
        let key = Key(facts: request.facts, template: request.template, aiEnabled: aiEnabled)
        Section("Weekly summary") {
            Text(worded?.key == key ? worded?.text ?? request.template : request.template)
                .task(id: key) {
                    // The row reappears on scrolling; do not ask the model again.
                    guard worded?.key != key else { return }
                    let text = await WellbeingAssistant.system.summary(for: report)
                    if !Task.isCancelled { worded = (key, text) }
                }
        }
    }
}
