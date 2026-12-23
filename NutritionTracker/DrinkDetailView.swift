import SwiftUI

/// Serving chips, a one-line summary and, behind Edit, the numbers.
struct DrinkDetailView: View {
    @ObservedObject var library: DrinkLibrary
    @ObservedObject var settings = SettingsManager.shared
    let canSave: Bool
    let onAdd: (DrinkDraft) -> Void

    @State private var draft: DrinkDraft
    @State private var volumeText: String
    @State private var showingCustomVolume: Bool
    @State private var showingFields: Bool
    @State private var saveToMine: Bool

    init(draft: DrinkDraft, library: DrinkLibrary, canSave: Bool, onAdd: @escaping (DrinkDraft) -> Void) {
        self.library = library
        self.canSave = canSave
        self.onAdd = onAdd
        _draft = State(initialValue: draft)
        let custom = draft.servingLabel == nil
        _showingCustomVolume = State(initialValue: custom)
        _volumeText = State(initialValue: custom ? draft.volumeMl.map {
            SettingsManager.shared.formatVolume($0)
        } ?? "" : "")
        _showingFields = State(initialValue: draft.isCustom)
        // On for an online result, so it is there next time without searching again.
        _saveToMine = State(initialValue: canSave && !draft.isCustom)
    }

    var body: some View {
        Form {
            if draft.isCustom {
                Section {
                    TextField("Name", text: $draft.name)
                        .accessibilityIdentifier("drinkName")
                }
            }

            Section(header: Text("Serving")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    ForEach(draft.servings.sorted { $0.ml < $1.ml }, id: \.self) { serving in
                        chip(serving.label, detail: settings.formatVolumeWithUnit(serving.ml),
                             selected: !showingCustomVolume && draft.servingLabel == serving.label) {
                            showingCustomVolume = false
                            draft.select(serving)
                        }
                        .accessibilityIdentifier("serving.\(serving.label)")
                    }
                    chip("Custom", detail: settings.measurementUnit.volumeUnit, selected: showingCustomVolume) {
                        showingCustomVolume = true
                        volumeText = draft.volumeMl.map { settings.formatVolume($0) } ?? ""
                    }
                    .accessibilityIdentifier("serving.Custom")
                }
                if showingCustomVolume {
                    HStack {
                        TextField("Volume", text: Binding(get: { volumeText }, set: {
                            volumeText = $0
                            draft.setVolumeText($0, unit: settings.measurementUnit)
                        }))
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("drinkVolume")
                        Text(settings.measurementUnit.volumeUnit)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Section {
                // A custom drink has nothing to sum up until something is typed.
                if !draft.summary(settings).isEmpty {
                    Text(draft.summary(settings))
                        .font(.headline)
                        .accessibilityIdentifier("drinkSummary")
                }
                DatePicker("Time", selection: $draft.time, displayedComponents: [.date, .hourAndMinute])
                if !draft.isCustom {
                    Button(showingFields ? "Hide Numbers" : "Edit") { showingFields.toggle() }
                        .accessibilityIdentifier("drinkEdit")
                }
            }

            if showingFields {
                Section(header: Text("Nutrition Information")) {
                    field("Carbohydrates (g)", .carbs, draft.carbs, id: "drinkCarbs")
                    field("Protein (g)", .protein, draft.protein, id: "drinkProtein")
                    field("Calories (kcal)", .calories, draft.calories, id: "drinkCalories")
                    field("Caffeine (mg, optional)", .caffeine, draft.caffeine, id: "drinkCaffeine")
                    Toggle("Alcoholic", isOn: $draft.isAlcoholic)
                }
            }

            if canSave {
                Section {
                    Toggle("Save to My Drinks", isOn: $saveToMine)
                        .accessibilityIdentifier("drinkSaveToMine")
                }
            }
        }
        // Typing into a filled number replaces it.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) {
            guard let field = $0.object as? UITextField, field.keyboardType == .decimalPad else { return }
            // Later, or the tap that started editing moves the cursor again.
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .navigationTitle(draft.isCustom ? "Custom Drink" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let template = draft.template {
                    Button {
                        library.toggleFavorite(draft.snapshot() ?? template, volumeMl: draft.volumeMl,
                                               servingLabel: draft.servingLabel)
                    } label: {
                        Image(systemName: library.isFavorite(template.name) ? "star.fill" : "star")
                    }
                    .accessibilityLabel(library.isFavorite(template.name) ? "Remove favorite" : "Add favorite")
                }
            }
        }
        // Not a toolbar item: a side toolbar (wide iPhones) can leave it out.
        .safeAreaInset(edge: .bottom) {
            Button {
                if saveToMine, let template = draft.templateToSave() {
                    library.save(template, catalog: NutritionDatabase.shared.drinks)
                }
                onAdd(draft)
            } label: {
                Text("Save")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!draft.isValid)
            .accessibilityIdentifier("drinkSave")
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private func chip(_ title: String, detail: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundColor(selected ? .white : .primary)
            .background(selected ? Color.accentColor : Color(.secondarySystemFill))
            .cornerRadius(10)
        }
        // Without this a Form row would run every chip's action on one tap.
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Writes go through the binding's setter, so only what the user types counts as an edit.
    private func field(_ title: String, _ field: DrinkDraft.Field, _ value: String, id: String) -> some View {
        HStack {
            Text(title)
            TextField(title, text: Binding(get: { value }, set: { if $0 != value { draft.set(field, $0) } }))
                .keyboardType(.decimalPad)
                .accessibilityIdentifier(id)
        }
    }
}
