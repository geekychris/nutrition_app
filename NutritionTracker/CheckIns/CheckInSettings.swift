import Foundation
import Combine

/// Which check-ins are on, how often, and until when "Not now" hides them.
/// All are off until the user turns them on.
final class CheckInSettings: ObservableObject {
    static let shared = CheckInSettings()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ kind: BodyMeasurementKind, _ name: String) -> String {
        "checkIn.\(kind.rawValue).\(name)"
    }

    func isEnabled(_ kind: BodyMeasurementKind) -> Bool {
        defaults.bool(forKey: key(kind, "enabled"))
    }

    var anyEnabled: Bool { CheckInRules.kinds.contains(where: isEnabled) }

    /// Turning a check-in on also ends an earlier "Not now".
    func setEnabled(_ enabled: Bool, for kind: BodyMeasurementKind) {
        objectWillChange.send()
        defaults.set(enabled, forKey: key(kind, "enabled"))
        if enabled { defaults.removeObject(forKey: key(kind, "snoozedUntil")) }
    }

    func interval(for kind: BodyMeasurementKind) -> CheckInInterval {
        defaults.string(forKey: key(kind, "interval")).flatMap(CheckInInterval.init(rawValue:)) ?? .twoWeeks
    }

    func setInterval(_ interval: CheckInInterval, for kind: BodyMeasurementKind) {
        objectWillChange.send()
        defaults.set(interval.rawValue, forKey: key(kind, "interval"))
    }

    func snoozedUntil(_ kind: BodyMeasurementKind) -> Date? {
        defaults.object(forKey: key(kind, "snoozedUntil")) as? Date
    }

    func snooze(_ kind: BodyMeasurementKind, now: Date, calendar: Calendar) {
        objectWillChange.send()
        defaults.set(CheckInRules.snoozeEnd(now, calendar: calendar), forKey: key(kind, "snoozedUntil"))
    }
}
