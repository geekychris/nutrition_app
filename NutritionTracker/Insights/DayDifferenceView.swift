import SwiftUI
import SwiftData

/// "What was different?" for one day, or for the day before one night.
struct DayDifferenceView: View {
    struct Request: Identifiable {
        let id = UUID()
        /// The day whose food, drink and habits are compared.
        let day: Date
        let isNight: Bool
    }

    let request: Request

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var result: DayComparisonResult?
    @State private var errorMessage: String?

    private let text = InsightText()

    var body: some View {
        NavigationStack {
            List {
                Section(header) {
                    if let errorMessage {
                        Text(errorMessage)
                    } else if let result {
                        if case .differences(let differences) = result {
                            ForEach(Array(differences.enumerated()), id: \.offset) { _, difference in
                                Text(text.line(difference))
                            }
                        } else if let message = text.message(result) {
                            Text(message)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }

                Section {
                    Text("Your typical day is the middle value of the 28 days before. " + InsightText.footer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("What was different?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
        .task { await load() }
    }

    private var header: String {
        let date = request.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let soFar = isInProgress ? " so far" : ""
        return (request.isNight ? "Before the night after \(date)" : date) + soFar
    }

    private var isInProgress: Bool {
        DayComparison.isInProgress(day: request.day, now: Date(), calendar: .current)
    }

    private func load() async {
        let inProgress = isInProgress
        let container = modelContext.container
        let disabled = WellbeingSettings.shared.disabled
        let day = request.day
        let calendar = Calendar.current
        do {
            result = try await Task.detached(priority: .userInitiated) {
                let input = try InsightLoader.load(container: container, disabled: disabled, calendar: calendar)
                let days = InsightDays.build(input, calendar: calendar)
                return DayComparison.compare(day: day, days: days, calendar: calendar, inProgress: inProgress)
            }.value
        } catch {
            errorMessage = "Could not read your data: \(error.localizedDescription)"
        }
    }
}
