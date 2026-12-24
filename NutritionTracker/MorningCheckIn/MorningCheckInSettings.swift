import Foundation
import Combine

/// The switch for the morning check-in, and the day it was last done or skipped.
final class MorningCheckInSettings: ObservableObject {
    static let shared = MorningCheckInSettings()

    private static let disabledKey = "morningCheckInDisabled"
    private static let handledKey = "morningCheckInHandledDay"
    private let defaults: UserDefaults

    /// On by default, so only "off" is stored.
    @Published private(set) var isEnabled: Bool
    @Published private(set) var handledDay: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = !defaults.bool(forKey: Self.disabledKey)
        handledDay = defaults.string(forKey: Self.handledKey)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(!enabled, forKey: Self.disabledKey)
    }

    func markHandled(_ now: Date, calendar: Calendar) {
        handledDay = Self.key(now, calendar: calendar)
        defaults.set(handledDay, forKey: Self.handledKey)
    }

    func isHandled(_ now: Date, calendar: Calendar) -> Bool {
        handledDay == Self.key(now, calendar: calendar)
    }

    private static func key(_ date: Date, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(day.year!)-\(day.month!)-\(day.day!)"
    }
}
