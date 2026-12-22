import Foundation
import Combine

/// Which well-being kinds are shown. Only the turned-off ones are stored, so
/// every kind, including ones added later, is on by default.
final class WellbeingSettings: ObservableObject {
    static let shared = WellbeingSettings()

    private static let key = "wellbeingDisabledKinds"
    private let defaults: UserDefaults

    @Published private(set) var disabled: Set<WellbeingKind>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.key) ?? []
        disabled = Set(stored.compactMap(WellbeingKind.init(rawValue:)))
    }

    func isEnabled(_ kind: WellbeingKind) -> Bool {
        !disabled.contains(kind)
    }

    func setEnabled(_ enabled: Bool, for kind: WellbeingKind) {
        if enabled {
            disabled.remove(kind)
        } else {
            disabled.insert(kind)
        }
        defaults.set(disabled.map(\.rawValue).sorted(), forKey: Self.key)
    }
}
