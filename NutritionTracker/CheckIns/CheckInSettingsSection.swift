import SwiftUI

/// Settings for the periodic weight and blood pressure check-ins.
struct CheckInSettingsSection: View {
    @ObservedObject private var checkIns = CheckInSettings.shared
    @ObservedObject private var wellbeing = WellbeingSettings.shared

    var body: some View {
        Section {
            rows("Weight", .weight)
            rows("Blood pressure", .bloodPressure)
        } header: {
            Text("Check-ins")
        } footer: {
            Text("A card appears on Today when a reading is due. Turning off Body under Well-being hides check-ins.")
                .font(.caption)
        }
        .disabled(!wellbeing.isEnabled(.body))
    }

    @ViewBuilder
    private func rows(_ title: String, _ kind: BodyMeasurementKind) -> some View {
        Toggle(title, isOn: Binding(
            get: { checkIns.isEnabled(kind) },
            set: { checkIns.setEnabled($0, for: kind) }))
        if checkIns.isEnabled(kind) {
            Picker("How often", selection: Binding(
                get: { checkIns.interval(for: kind) },
                set: { checkIns.setInterval($0, for: kind) })) {
                ForEach(CheckInInterval.allCases, id: \.self) { interval in
                    Text(interval.title).tag(interval)
                }
            }
            .accessibilityLabel("How often to check in: \(title)")
        }
    }
}
