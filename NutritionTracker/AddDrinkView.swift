import SwiftData
import SwiftUI

/// Pick a drink: favorites and recents first, or search, then a serving.
struct AddDrinkView: View {
    @Binding var drinks: [Drink]
    let mealTime: Date
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject private var library = DrinkLibrary.shared

    @State private var query = ""
    @State private var path: [Route] = []
    @State private var history: [Drink] = []

    private enum Route: Hashable {
        case drink(DrinkTemplate, volumeMl: Double?, servingLabel: String?, canSave: Bool)
        case custom(String)
        case category(String)
        case online(String)
    }

    private static let common = ["Coffee (Black)", "Latte", "Cappuccino", "Tea (Unsweetened)",
                                 "Water", "Coca-Cola", "Beer (Regular)", "Wine (Red)"]

    private var catalog: [DrinkTemplate] { NutritionDatabase.shared.drinks }

    init(drinks: Binding<[Drink]>, mealTime: Date) {
        _drinks = drinks
        self.mealTime = mealTime
    }

    var body: some View {
        NavigationStack(path: $path) {
            // Once per render: it matches up to 200 saved drinks against the catalog.
            let recents = recents
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    browseSections(recents)
                    otherWays
                } else {
                    // Above the matches, which can be long enough to bury them.
                    otherWays
                    Section {
                        ForEach(NutritionDatabase.shared.searchDrinks(query, extra: library.saved)) {
                            row($0, recents: recents)
                        }
                    }
                }
            }
            .navigationTitle("Add Drink")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search drinks")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(for: Route.self) { destination($0) }
            .onAppear { history = (try? modelContext.fetch(RecentDrinks.descriptor)) ?? [] }
        }
    }

    /// From saved meals and the meal being edited.
    private var recents: [RecentDrink] {
        RecentDrinks.from(records: drinks + history, catalog: library.saved + catalog)
    }

    private var otherWays: some View {
        Section {
            Button("Custom drink") { path.append(.custom(query)) }
            Button(query.isEmpty ? "Search online" : "Search online for \"\(query)\"") {
                path.append(.online(query))
            }
        }
    }

    private func isName(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }

    @ViewBuilder
    private func browseSections(_ recents: [RecentDrink]) -> some View {
        if !library.favorites.isEmpty {
            Section(header: Text("Favorites")) {
                ForEach(library.favorites, id: \.template.name) { favorite in
                    // Adding a drink updates its favorite, so this is also how it was last had.
                    quickRow(library.current(favorite.template, catalog: catalog),
                             volumeMl: favorite.volumeMl, servingLabel: favorite.servingLabel)
                }
            }
        }
        // Each drink has one row: a favorite is not repeated under Recent or Common.
        let others = recents.filter { !library.isFavorite($0.template.name) }
        if !others.isEmpty {
            Section(header: Text("Recent")) {
                ForEach(others, id: \.template.name) {
                    quickRow($0.template, volumeMl: $0.volumeMl, servingLabel: $0.servingLabel)
                }
            }
        }
        if !library.saved.isEmpty {
            Section(header: Text("My drinks")) {
                ForEach(library.saved) { row($0, recents: recents) }
                    .onDelete { offsets in
                        offsets.map { library.saved[$0].name }.forEach(library.deleteSaved)
                    }
            }
        }
        let common = Self.common.filter { name in
            !library.isFavorite(name) && !recents.contains { isName($0.template.name, name) }
        }
        Section(header: Text("Common")) {
            ForEach(common.compactMap { name in catalog.first { $0.name == name } }) { row($0, recents: recents) }
        }
        Section(header: Text("Browse")) {
            ForEach(DrinkCategory.all, id: \.self) { category in
                NavigationLink(category, value: Route.category(category))
            }
        }
    }

    private func row(_ template: DrinkTemplate, recents: [RecentDrink]) -> some View {
        Button {
            let last = recents.first { isName($0.template.name, template.name) }
            path.append(.drink(template, volumeMl: last?.volumeMl, servingLabel: last?.servingLabel,
                               canSave: false))
        } label: {
            label(template, detail: "\(template.category) • \(String(format: "%.0f", template.nutritionPer100ml.calories)) kcal/100 ml")
        }
        .accessibilityIdentifier("drinkRow.\(template.name)")
    }

    /// A favorite or recent drink: the plus button adds it with its last serving in one tap.
    private func quickRow(_ template: DrinkTemplate, volumeMl: Double?, servingLabel: String?) -> some View {
        let draft = DrinkDraft(template: template, volumeMl: volumeMl,
                               servingLabel: servingLabel, time: mealTime)
        let serving = draft.servingLabel ?? draft.volumeMl.map { settings.formatVolumeWithUnit($0) } ?? ""
        return HStack {
            Button {
                path.append(.drink(template, volumeMl: volumeMl, servingLabel: servingLabel, canSave: false))
            } label: {
                label(template, detail: draft.summary(settings))
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("drinkRow.\(template.name)")
            Button {
                add(draft)
            } label: {
                Image(systemName: "plus.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Add \(serving) \(template.name)")
            .accessibilityIdentifier("quickAdd.\(template.name)")
        }
    }

    private func label(_ template: DrinkTemplate, detail: String) -> some View {
        VStack(alignment: .leading) {
            Text(template.name)
                .foregroundColor(.primary)
            Text(detail)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case let .drink(template, volumeMl, servingLabel, canSave):
            DrinkDetailView(draft: DrinkDraft(template: template, volumeMl: volumeMl,
                                              servingLabel: servingLabel, time: mealTime),
                            library: library, canSave: canSave, onAdd: add)
        case let .custom(name):
            DrinkDetailView(draft: DrinkDraft(customNamed: name, time: mealTime),
                            library: library, canSave: true, onAdd: add)
        case let .category(category):
            let recents = recents
            List(catalog.filter { $0.category == category }) { row($0, recents: recents) }
                .navigationTitle(category)
        case let .online(text):
            OnlineDrinkSearchView(query: text) { template in
                path.append(.drink(template, volumeMl: nil, servingLabel: nil, canSave: true))
            }
        }
    }

    private func add(_ draft: DrinkDraft) {
        guard let drink = draft.makeDrink() else { return }
        // A custom drink that shares a favorite's name has no servings or category to keep.
        library.recordUse(drink.name, volumeMl: drink.volume, servingLabel: draft.servingLabel,
                          template: draft.isCustom ? nil : draft.snapshot())
        drinks.append(drink)
        dismiss()
    }
}
