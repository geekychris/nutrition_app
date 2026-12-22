import SwiftUI

/// Pick a drink: recents and favorites first, then search, then a serving.
struct AddDrinkView: View {
    @Binding var drinks: [Drink]
    let mealTime: Date
    @Environment(\.dismiss) var dismiss
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject private var library = DrinkLibrary.shared

    @State private var query = ""
    @State private var path: [Route] = []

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
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    browseSections
                } else {
                    Section {
                        ForEach(NutritionDatabase.shared.searchDrinks(query, extra: library.saved)) { row($0) }
                    }
                }
                Section {
                    Button("Custom drink") { path.append(.custom(query)) }
                    Button(query.isEmpty ? "Search online" : "Search online for \"\(query)\"") {
                        path.append(.online(query))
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
        }
    }

    @ViewBuilder
    private var browseSections: some View {
        if !library.recents.isEmpty {
            Section(header: Text("Recent")) {
                ForEach(library.recents, id: \.template.name) { recent in
                    quickRow(library.resolve(recent, catalog: catalog), last: recent)
                }
            }
        }
        // A favorite that is also recent is already listed above.
        let favorites = library.favorites.filter { library.lastUse(of: $0.name) == nil }
        if !favorites.isEmpty {
            Section(header: Text("Favorites")) {
                ForEach(favorites) { quickRow(library.current($0, catalog: catalog), last: nil) }
            }
        }
        if !library.saved.isEmpty {
            Section(header: Text("My drinks")) {
                ForEach(library.saved) { row($0) }
                    .onDelete { offsets in
                        offsets.map { library.saved[$0].name }.forEach(library.deleteSaved)
                    }
            }
        }
        // Recent drinks are not repeated here, so each name has one row.
        let common = Self.common.filter { library.lastUse(of: $0) == nil && !library.isFavorite($0) }
        Section(header: Text("Common")) {
            ForEach(common.compactMap { name in catalog.first { $0.name == name } }) { row($0) }
        }
        Section(header: Text("Browse")) {
            ForEach(DrinkCategory.all, id: \.self) { category in
                NavigationLink(category, value: Route.category(category))
            }
        }
    }

    private func open(_ template: DrinkTemplate) -> Route {
        let last = library.lastUse(of: template.name)
        return .drink(template, volumeMl: last?.volumeMl, servingLabel: last?.servingLabel, canSave: false)
    }

    private func row(_ template: DrinkTemplate) -> some View {
        Button {
            path.append(open(template))
        } label: {
            label(template, detail: "\(template.category) • \(String(format: "%.0f", template.nutritionPer100ml.calories)) kcal/100 ml")
        }
        .accessibilityIdentifier("drinkRow.\(template.name)")
    }

    /// A recent or favorite: the plus button adds it with its last serving in one tap.
    private func quickRow(_ template: DrinkTemplate, last: RecentDrink?) -> some View {
        let draft = DrinkDraft(template: template, volumeMl: last?.volumeMl,
                               servingLabel: last?.servingLabel, time: mealTime)
        let serving = draft.servingLabel ?? draft.volumeMl.map { settings.formatVolumeWithUnit($0) } ?? ""
        return HStack {
            Button {
                path.append(open(template))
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
            List(catalog.filter { $0.category == category }) { row($0) }
                .navigationTitle(category)
        case let .online(text):
            OnlineDrinkSearchView(query: text) { template in
                path.append(.drink(template, volumeMl: nil, servingLabel: nil, canSave: true))
            }
        }
    }

    private func add(_ draft: DrinkDraft) {
        guard let drink = draft.makeDrink() else { return }
        library.record(draft)
        drinks.append(drink)
        dismiss()
    }
}
