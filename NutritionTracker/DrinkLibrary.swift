import Foundation
import SwiftData

/// A drink as last added.
struct RecentDrink: Hashable {
    var template: DrinkTemplate
    var volumeMl: Double
    var servingLabel: String?
}

/// Recent drinks come from the drinks saved in meals, so they need no storage of their own,
/// include older history and follow whichever store is in use.
enum RecentDrinks {
    static var descriptor: FetchDescriptor<Drink> {
        var descriptor = FetchDescriptor<Drink>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 200
        return descriptor
    }

    /// One per name, newest first. `catalog` holds the saved and bundled drinks.
    static func from(records: [Drink], catalog: [DrinkTemplate], limit: Int = 8) -> [RecentDrink] {
        var seen = Set<String>()
        var recents: [RecentDrink] = []
        for record in records.sorted(by: { $0.timestamp > $1.timestamp }) {
            guard recents.count < limit else { break }
            guard record.volume > 0, seen.insert(record.name.lowercased()).inserted else { continue }
            let known = catalog.first { $0.name.caseInsensitiveCompare(record.name) == .orderedSame }
            let template = known.flatMap { matches(record, $0) ? $0 : nil }
                ?? .per100ml(of: record, like: known)
            recents.append(RecentDrink(
                template: template, volumeMl: record.volume,
                servingLabel: template.servings.first { abs($0.ml - record.volume) < 0.5 }?.label))
        }
        return recents
    }

    /// Whether the record is just the catalog's drink at that volume, as rounded when added.
    private static func matches(_ record: Drink, _ template: DrinkTemplate) -> Bool {
        guard let plain = DrinkDraft(template: template, volumeMl: record.volume,
                                     time: record.timestamp).makeDrink() else { return false }
        return plain.calories == record.calories && plain.carbohydrates == record.carbohydrates
            && plain.protein == record.protein && plain.caffeineMg == record.caffeineMg
            && plain.isAlcoholic == record.isAlcoholic
    }
}

/// A starred drink and the serving it was last had in.
struct FavoriteDrink: Codable, Hashable {
    var template: DrinkTemplate
    var volumeMl: Double?
    var servingLabel: String?
}

/// The user's favorite and saved drinks. Kept on this device only (UserDefaults),
/// so that the synced meal store's schema does not change.
final class DrinkLibrary: ObservableObject {
    static var shared = DrinkLibrary()
    static let favoritesKey = "drinks.favorites.v1"
    static let savedKey = "drinks.saved.v1"

    private let defaults: UserDefaults
    @Published private(set) var favorites: [FavoriteDrink] {
        didSet { store(favorites, Self.favoritesKey) }
    }
    @Published private(set) var saved: [DrinkTemplate] {
        didSet { store(saved, Self.savedKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Self.load(defaults, Self.favoritesKey)
        saved = Self.load(defaults, Self.savedKey)
    }

    private static func load<T: Decodable>(_ defaults: UserDefaults, _ key: String) -> [T] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([T].self, from: $0) } ?? []
    }

    private func store<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private func favoriteIndex(_ name: String) -> Int? {
        favorites.firstIndex { $0.template.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func isFavorite(_ name: String) -> Bool {
        favoriteIndex(name) != nil
    }

    func toggleFavorite(_ template: DrinkTemplate, volumeMl: Double? = nil, servingLabel: String? = nil) {
        if let index = favoriteIndex(template.name) {
            favorites.remove(at: index)
        } else {
            favorites.append(FavoriteDrink(template: template, volumeMl: volumeMl, servingLabel: servingLabel))
        }
    }

    /// Remembers the serving and numbers of a favorite that was added to a meal.
    func recordUse(_ name: String, volumeMl: Double, servingLabel: String?,
                   template: DrinkTemplate? = nil) {
        guard let index = favoriteIndex(name) else { return }
        var favorite = favorites[index]
        favorite.volumeMl = volumeMl
        favorite.servingLabel = servingLabel
        if let template {
            favorite.template = template
        }
        favorites[index] = favorite
    }

    /// The current version of a drink, so data fixes reach old favorites.
    /// Numbers the user edited are kept.
    func current(_ snapshot: DrinkTemplate, catalog: [DrinkTemplate]) -> DrinkTemplate {
        if snapshot.userEdited == true { return snapshot }
        return saved.first { $0.name == snapshot.name } ?? catalog.first { $0.name == snapshot.name } ?? snapshot
    }

    /// Saves to My Drinks, replacing one of the same name. A bundled drink's name gets " (saved)".
    @discardableResult
    func save(_ template: DrinkTemplate, catalog: [DrinkTemplate]) -> DrinkTemplate {
        var drink = template
        if catalog.contains(where: { $0.name.caseInsensitiveCompare(drink.name) == .orderedSame }) {
            drink.name += " (saved)"
        }
        saved = [drink] + saved.filter { $0.name.caseInsensitiveCompare(drink.name) != .orderedSame }
        return drink
    }

    func deleteSaved(_ name: String) {
        saved.removeAll { $0.name == name }
    }
}
