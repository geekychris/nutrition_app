import SwiftUI
import SwiftData
import Charts

/// The Activity section of Summary: active minutes per week, by kind.
struct ActivityHistoryView: View {
    /// A query, so it follows whichever container is in use (the Scenario Lab's too).
    @Query(sort: \ActivityEntry.start) private var entries: [ActivityEntry]

    var body: some View {
        let weeks = ActivityRules.weeklyTotals(entries, endingOn: Date(), calendar: .current)
        VStack(spacing: 16) {
            if weeks.isEmpty {
                Text("No activity recorded yet")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                chart(weeks)
                ForEach(weeks, id: \.weekStart) { week in
                    row(week)
                }
            }
        }
        .padding(.horizontal)
    }

    private func chart(_ weeks: [ActivityWeek]) -> some View {
        VStack(alignment: .leading) {
            Text("Active minutes per week")
                .font(.headline)
            Chart {
                ForEach(weeks, id: \.weekStart) { week in
                    ForEach(week.byKind, id: \.kind) { part in
                        BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear),
                                y: .value("Minutes", part.minutes))
                            .foregroundStyle(by: .value("Kind", part.kind.rawValue.capitalized))
                            .accessibilityLabel(
                                "\(part.kind.rawValue.capitalized), week of \(week.weekStart.formatted(date: .abbreviated, time: .omitted))")
                            .accessibilityValue("\(part.minutes) minutes")
                    }
                }
            }
            .frame(height: 200)
        }
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
    }

    private func row(_ week: ActivityWeek) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Week of \(week.weekStart, style: .date)")
                .font(.headline)
            Text("\(week.total) active min")
                .font(.title3)
                .bold()
            ForEach(week.byKind, id: \.kind) { part in
                HStack {
                    Text(part.kind.rawValue.capitalized)
                    Spacer()
                    Text("\(part.minutes) min")
                        .monospacedDigit()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.gray.opacity(0.1))
        .cornerRadius(10)
        .accessibilityElement(children: .combine)
    }
}
