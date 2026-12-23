import Foundation

/// The kinds of well-being entry, one per model. The raw values are persisted
/// in UserDefaults (see `WellbeingSettings`), so never rename them.
enum WellbeingKind: String, CaseIterable, Identifiable {
    case sleep, activity, sunlight, stress, body

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .activity: return "Activity"
        case .sunlight: return "Sunlight"
        case .stress: return "Stress"
        case .body: return "Body"
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .sleep: return "bed.double"
        case .activity: return "figure.walk"
        case .sunlight: return "sun.max"
        case .stress: return "brain.head.profile"
        case .body: return "heart.text.square"
        }
    }

    /// One line describing the measured value; "—" when it is missing.
    static func summary(of entry: any WellbeingEntry, unit: MeasurementUnit) -> String {
        switch entry {
        case let sleep as SleepEntry:
            let duration = "\(sleep.asleepMinutes / 60) h \(sleep.asleepMinutes % 60) min"
            return sleep.quality.map { "\(duration) · quality \($0) of 5" } ?? duration
        case let activity as ActivityEntry:
            return "\(activity.kind.rawValue.capitalized) · \(activity.durationMinutes) min"
        case let sunlight as SunlightEntry:
            return SunlightRules.text(minutes: sunlight.minutes, isManual: sunlight.source == .manual)
        case let stress as StressEntry:
            return ([StressRules.label(stress.level)]
                    + (stress.tags.isEmpty ? [] : [stress.tags.map(\.label).joined(separator: ", ")]))
                .joined(separator: " · ")
        case let measurement as BodyMeasurement:
            return summary(of: measurement, unit: unit)
        default:
            return "—"
        }
    }

    private static func summary(of measurement: BodyMeasurement, unit: MeasurementUnit) -> String {
        switch measurement.kind {
        case .weight:
            guard let kg = measurement.weightKg else { return "—" }
            return unit == .imperial
                ? String(format: "%.1f lb", kg * 2.20462)
                : String(format: "%.1f kg", kg)
        case .bloodPressure:
            guard let systolic = measurement.systolic, let diastolic = measurement.diastolic else { return "—" }
            return "\(systolic)/\(diastolic)"
        }
    }
}
