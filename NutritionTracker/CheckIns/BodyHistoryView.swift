import SwiftUI
import SwiftData
import Charts

/// The Body section of Summary: weight and blood pressure over the last 12 months.
/// Numbers only: no categories, targets or advice.
struct BodyHistoryView: View {
    /// A query, so it follows whichever container is in use (the Scenario Lab's too).
    @Query(sort: \BodyMeasurement.timestamp) private var entries: [BodyMeasurement]
    @ObservedObject private var settings = SettingsManager.shared

    var body: some View {
        let calendar = Calendar.current
        let since = calendar.date(byAdding: .year, value: -1, to: calendar.startOfDay(for: Date()))!
        let unit = settings.measurementUnit
        VStack(spacing: 16) {
            weightCard(BodyHistory.weightPoints(entries, unit: unit, since: since), unit: unit)
            pressureCard(BodyHistory.pressurePoints(entries, since: since))
        }
        .padding(.horizontal)
    }

    private func weightCard(_ points: [BodyHistory.WeightPoint], unit: MeasurementUnit) -> some View {
        func text(_ value: Double) -> String {
            "\(String(format: "%.1f", value)) \(unit.bodyWeightUnit)"
        }
        return card("Weight (\(unit.bodyWeightUnit))",
                    latest: points.last.map { (text($0.value), $0.date) },
                    empty: "No weight recorded yet") {
            Chart(Array(points.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Date", point.date), y: .value("Weight", point.value))
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", point.date), y: .value("Weight", point.value))
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(text(point.value))
            }
            .chartYScale(domain: .automatic(includesZero: false))
        }
    }

    private func pressureCard(_ points: [BodyHistory.PressurePoint]) -> some View {
        card("Blood pressure (mmHg)",
             latest: points.last.map { ("\($0.systolic)/\($0.diastolic) mmHg", $0.date) },
             empty: "No blood pressure recorded yet") {
            Chart(Array(points.enumerated()), id: \.offset) { _, point in
                series("Systolic", point.systolic, on: point.date)
                series("Diastolic", point.diastolic, on: point.date)
            }
            .chartYScale(domain: .automatic(includesZero: false))
        }
    }

    @ChartContentBuilder
    private func series(_ name: String, _ value: Int, on date: Date) -> some ChartContent {
        LineMark(x: .value("Date", date), y: .value("mmHg", value), series: .value("Reading", name))
            .foregroundStyle(by: .value("Reading", name))
            .accessibilityHidden(true)
        PointMark(x: .value("Date", date), y: .value("mmHg", value))
            .foregroundStyle(by: .value("Reading", name))
            .symbol(by: .value("Reading", name))
            .accessibilityLabel("\(name), \(date.formatted(date: .abbreviated, time: .omitted))")
            .accessibilityValue("\(value) mmHg")
    }

    private func card(_ title: String, latest: (value: String, date: Date)?, empty: String,
                      @ViewBuilder chart: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let latest {
                VStack(alignment: .leading) {
                    Text(latest.value)
                        .font(.title3)
                        .bold()
                    Text(latest.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                chart()
                    .frame(height: 180)
            } else {
                Text(empty)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
    }
}
