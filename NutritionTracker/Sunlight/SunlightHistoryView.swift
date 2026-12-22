import SwiftUI
import SwiftData
import Charts

/// The Sunlight section of Summary: daily time in daylight over 7 or 30 days.
struct SunlightHistoryView: View {
    /// A query, so it follows whichever container is in use (the Scenario Lab's too).
    @Query(sort: \SunlightEntry.day) private var entries: [SunlightEntry]
    @State private var days = 7

    private let calendar = Calendar.current

    var body: some View {
        let series = SunlightRules.series(entries, days: days, endingOn: Date(), calendar: calendar)
        VStack(spacing: 16) {
            Picker("Window", selection: $days) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)

            if let average = SunlightRules.average(series) {
                history(series, average: average)
            } else {
                Text("No sunlight recorded yet")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func history(_ series: [SunlightDay], average: Double) -> some View {
        let domain = series[0].day...InsightDays.day(series[series.count - 1].day, adding: 1, calendar: calendar)

        VStack(alignment: .leading) {
            Text("Average of recorded days")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(Int(average.rounded())) min")
                .font(.title3)
                .bold()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading) {
            Text("Minutes per day")
                .font(.headline)
            Chart(series.filter { $0.minutes != nil }, id: \.day) { day in
                BarMark(x: .value("Date", day.day, unit: .day),
                        y: .value("Minutes", day.minutes ?? 0))
                    .accessibilityHidden(true)
                // A point, so that a recorded 0 shows and a missing day does not.
                PointMark(x: .value("Date", day.day, unit: .day),
                          y: .value("Minutes", day.minutes ?? 0))
                    .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue("\(day.minutes ?? 0) minutes")
            }
            .chartXScale(domain: domain)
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
                    .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted))
            .accessibilityValue(day.minutes == nil ? "Not recorded" : text(day))
        }
    }

    private func text(_ day: SunlightDay) -> String {
        guard let minutes = day.minutes else { return "—" }
        return SunlightRules.text(minutes: minutes, isManual: day.isManual)
    }
}
