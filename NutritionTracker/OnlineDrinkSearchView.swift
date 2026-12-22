import SwiftUI

/// USDA branded and survey beverages, for drinks the app's list does not have.
struct OnlineDrinkSearchView: View {
    @State var query: String
    let onSelect: (DrinkTemplate) -> Void

    @State private var results: [DrinkTemplate] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchedQuery: String?

    var body: some View {
        List {
            if isSearching {
                ProgressView("Searching USDA database...")
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Search Failed", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .accessibilityIdentifier("onlineError")
                    Button("Try Again") { search() }
                        .buttonStyle(.bordered)
                }
            } else if results.isEmpty {
                Text(searchedQuery == nil ? "Enter a drink name and tap search." : "No drinks found. Try a different search term.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(results) { drink in
                    Button {
                        onSelect(drink)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(drink.name)
                                .foregroundColor(.primary)
                            Text("\(String(format: "%.0f", drink.nutritionPer100ml.calories)) kcal/100 ml")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Online Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search for a drink")
        .onSubmit(of: .search) { search() }
        .onAppear {
            // Not again when coming back from a result.
            if searchedQuery == nil { search() }
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !isSearching else { return }
        isSearching = true
        errorMessage = nil
        searchedQuery = text
        Task { @MainActor in
            do {
                results = try await NutritionAPIService.shared.searchDrinks(query: text)
            } catch {
                results = []
                errorMessage = NutritionAPIService.message(for: error)
            }
            isSearching = false
        }
    }
}
