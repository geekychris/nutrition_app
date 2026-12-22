import SwiftUI
import SwiftData
import Charts

/// The Sleep section of Summary: duration and quality over 7 or 30 days.
struct SleepHistoryView: View {
    /// A query, so it follows whichever container is in use (the Scenario Lab's too).
    @Query(sort: \SleepEntry.end) private var entries: [SleepEntry]
    @State private var days = 7

    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 16) {
            if SleepRules.nightsByWakeDay(entries, calendar: calendar).isEmpty {
                Text("No sleep recorded yet")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                history
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var history: some View {
        let today = Date()
        let series = SleepRules.series(entries, days: days, endingOn: today, calendar: calendar)
        let averages = SleepRules.averages(series)
        let weeks = SleepRules.weeklyAverages(entries, days: days, endingOn: today, calendar: calendar)
        let domain = series[0].day...InsightDays.day(series[series.count - 1].day, adding: 1, calendar: calendar)

        Picker("Window", selection: $days) {
            Text("7 days").tag(7)
            Text("30 days").tag(30)
        }
        .pickerStyle(.segmented)

        HStack(spacing: 30) {
            value("Average sleep", duration(averages.minutes))
            value("Average quality", rating(averages.quality))
        }

        card("Duration (hours)") {
            Chart(series.filter { $0.minutes != nil }, id: \.day) { night in
                BarMark(x: .value("Date", night.day, unit: .day),
                        y: .value("Hours", Double(night.minutes ?? 0) / 60))
                    .accessibilityLabel(night.day.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(duration(night.minutes.map(Double.init)))
            }
            .chartXScale(domain: domain)
        }

        card("Quality (1-5)") {
            Chart(series.filter { $0.quality != nil }, id: \.day) { night in
                LineMark(x: .value("Date", night.day, unit: .day),
                         y: .value("Quality", night.quality ?? 0))
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", night.day, unit: .day),
                          y: .value("Quality", night.quality ?? 0))
                    .accessibilityLabel(night.day.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue("Quality \(night.quality ?? 0) of 5")
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: 1...5)
        }

        if !weeks.isEmpty {
            Text("Weekly averages")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(weeks, id: \.weekStart) { week in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Week of \(week.weekStart, style: .date)")
                        .font(.headline)
                    HStack(spacing: 30) {
                        value("Sleep", duration(week.averages.minutes))
                        value("Quality", rating(week.averages.quality))
                        value("Nights", "\(week.averages.nights)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color.gray.opacity(0.1))
                .cornerRadius(10)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func card(_ title: String, @ViewBuilder chart: () -> some View) -> some View {
        VStack(alignment: .leading) {
            Text(title)
                .font(.headline)
            chart()
                .frame(height: 180)
        }
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
    }

    private func value(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.title3)
                .bold()
        }
        .accessibilityElement(children: .combine)
    }

    private func duration(_ minutes: Double?) -> String {
        guard let minutes else { return "—" }
        let total = Int(minutes.rounded())
        return "\(total / 60)h \(total % 60)m"
    }

    private func rating(_ quality: Double?) -> String {
        guard let quality else { return "—" }
        return String(format: "%.1f", quality)
    }
}
