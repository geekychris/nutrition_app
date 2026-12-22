import Foundation

/// A drink as last added.
struct RecentDrink: Codable, Hashable {
    var template: DrinkTemplate
    var volumeMl: Double
    var servingLabel: String?
    var edited: Bool
    var usedAt: Date
}

/// The user's recent, favorite and saved drinks. Kept on this device only (UserDefaults),
/// so that the synced meal store's schema does not change.
final class DrinkLibrary: ObservableObject {
    static var shared = DrinkLibrary()
    static let key = "drinkLibrary.v1"
    static let maxRecents = 20

    private struct Stored: Codable {
        var recents: [RecentDrink] = []
        var favorites: [DrinkTemplate] = []
        var saved: [DrinkTemplate] = []
    }

    private let defaults: UserDefaults
    @Published private var stored: Stored

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stored = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    var recents: [RecentDrink] { stored.recents }
    var favorites: [DrinkTemplate] { stored.favorites }
    var saved: [DrinkTemplate] { stored.saved }

    private func update(_ change: (inout Stored) -> Void) {
        change(&stored)
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.key)
        }
    }

    /// Remembers a drink that was added to a meal.
    func record(_ draft: DrinkDraft, at date: Date = Date()) {
        guard let template = draft.snapshot(), let ml = draft.volumeMl else { return }
        // Online drinks have no catalog row to pick up fixes from: keep what was added.
        let keep = draft.edited || template.source.hasPrefix(NutritionAPIService.drinkSource)
        let recent = RecentDrink(template: template, volumeMl: ml, servingLabel: draft.servingLabel,
                                 edited: keep, usedAt: date)
        update {
            $0.recents.removeAll { $0.template.name == template.name }
            $0.recents.insert(recent, at: 0)
            $0.recents = Array($0.recents.prefix(Self.maxRecents))
        }
    }

    /// The current version of a drink, so data fixes reach old favorites and unedited recents.
    func current(_ snapshot: DrinkTemplate, catalog: [DrinkTemplate]) -> DrinkTemplate {
        saved.first { $0.name == snapshot.name } ?? catalog.first { $0.name == snapshot.name } ?? snapshot
    }

    func resolve(_ recent: RecentDrink, catalog: [DrinkTemplate]) -> DrinkTemplate {
        recent.edited ? recent.template : current(recent.template, catalog: catalog)
    }

    func lastUse(of name: String) -> RecentDrink? {
        recents.first { $0.template.name == name }
    }

    func isFavorite(_ name: String) -> Bool {
        favorites.contains { $0.name == name }
    }

    func toggleFavorite(_ template: DrinkTemplate) {
        update {
            if let index = $0.favorites.firstIndex(where: { $0.name == template.name }) {
                $0.favorites.remove(at: index)
            } else {
                $0.favorites.append(template)
            }
        }
    }

    /// Saves to My Drinks, replacing one of the same name. A bundled drink's name gets " (saved)".
    @discardableResult
    func save(_ template: DrinkTemplate, catalog: [DrinkTemplate]) -> DrinkTemplate {
        var drink = template
        if catalog.contains(where: { $0.name.caseInsensitiveCompare(drink.name) == .orderedSame }) {
            drink.name += " (saved)"
        }
        update {
            $0.saved.removeAll { $0.name == drink.name }
            $0.saved.insert(drink, at: 0)
        }
        return drink
    }

    func deleteSaved(_ name: String) {
        update { $0.saved.removeAll { $0.name == name } }
    }
}
