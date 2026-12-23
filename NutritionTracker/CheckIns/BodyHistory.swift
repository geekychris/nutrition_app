import Foundation

/// The points of the body charts: every reading that is not dismissed, oldest first.
enum BodyHistory {
    struct WeightPoint {
        let date: Date
        /// In the unit asked for.
        let value: Double
    }

    struct PressurePoint {
        let date: Date
        let systolic: Int
        let diastolic: Int
    }

    static func weightPoints(_ entries: [BodyMeasurement], unit: MeasurementUnit,
                             since: Date) -> [WeightPoint] {
        shown(entries, .weight, since: since).compactMap { entry in
            entry.weightKg.map { WeightPoint(date: entry.timestamp, value: unit.bodyWeight(fromKg: $0)) }
        }
    }

    static func pressurePoints(_ entries: [BodyMeasurement], since: Date) -> [PressurePoint] {
        shown(entries, .bloodPressure, since: since).compactMap { entry in
            guard let systolic = entry.systolic, let diastolic = entry.diastolic else { return nil }
            return PressurePoint(date: entry.timestamp, systolic: systolic, diastolic: diastolic)
        }
    }

    private static func shown(_ entries: [BodyMeasurement], _ kind: BodyMeasurementKind,
                              since: Date) -> [BodyMeasurement] {
        entries
            .filter { $0.kind == kind && $0.status != .dismissed && $0.timestamp >= since }
            .sorted { $0.timestamp < $1.timestamp }
    }
}
