import SwiftUI
import SwiftData
import Charts

/// The Stress section of Summary: the level of each day over 7 or 30 days.
struct StressHistoryView: View {
    /// A query, so it follows whichever container is in use (the Scenario Lab's too).
    @Query(sort: \StressEntry.day) private var entries: [StressEntry]
    @State private var days = 7

    private let calendar = Calendar.current

    var body: some View {
        let series = StressRules.series(entries, days: days, endingOn: Date(), calendar: calendar)
        VStack(spacing: 16) {
            Picker("Window", selection: $days) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)

            if let average = StressRules.average(series) {
                history(series, average: average)
            } else {
                Text("No stress recorded yet")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func history(_ series: [StressDay], average: Double) -> some View {
        let domain = series[0].day...InsightDays.day(series[series.count - 1].day, adding: 1, calendar: calendar)
        let recorded = series.filter { $0.level != nil }

        VStack(alignment: .leading) {
            Text("Average of recorded days")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(average.formatted(.number.precision(.fractionLength(1)))) of 5")
                .font(.title3)
                .bold()
            Text("Recorded on \(recorded.count) of \(series.count) days · 1 = calm, 5 = very stressful")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading) {
            Text("Level per day")
                .font(.headline)
            Chart(recorded, id: \.day) { day in
                PointMark(x: .value("Date", day.day, unit: .day),
                          y: .value("Level", day.level ?? 0))
                    .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(StressRules.label(day.level ?? 0))
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: 1...5)
            .frame(height: 180)
        }
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)

        ForEach(series.reversed(), id: \.day) { day in
            HStack {
                Text(day.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                Spacer()
                Text(text(day))
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted))
            .accessibilityValue(day.level == nil ? "Not recorded" : text(day))
        }
    }

    private func text(_ day: StressDay) -> String {
        guard let level = day.level else { return "—" }
        return ([StressRules.label(level)] + day.tags.map(\.label)).joined(separator: ", ")
    }
}
