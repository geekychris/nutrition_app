import SwiftUI

/// The most-used activities as chips: one tap logs one. Nothing until there is history.
/// Imported workouts appear among the screen's suggestions, not here.
struct ActivityCard: View {
    let context: WellbeingDayCardContext

    private var usual: [UsualActivity] {
        if case .usualActivities(let usual) = context.content { return usual }
        return []
    }

    var body: some View {
        if !usual.isEmpty {
            Section("Activity") {
                ViewThatFits(in: .horizontal) {
                    HStack { chips }
                    VStack(alignment: .leading) { chips }
                }
            }
        }
    }

    private var chips: some View {
        ForEach(usual) { activity in
            Button {
                context.perform { model, day, now, persist in
                    try ActivityRules.log(activity, day: day, context: model, now: now,
                                          calendar: .current, persist: persist)
                }
            } label: {
                Text(activity.title)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: 44)
            }
            // Bordered, so that each chip takes its own taps in the List row.
            .buttonStyle(.bordered)
            .accessibilityLabel("Log \(activity.kind.rawValue.capitalized), \(activity.minutes) minutes")
        }
    }
}
