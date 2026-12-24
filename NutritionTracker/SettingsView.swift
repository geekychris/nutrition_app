import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject private var wellbeing = WellbeingSettings.shared
    @ObservedObject private var morningCheckIn = MorningCheckInSettings.shared
    
    var body: some View {
        NavigationView {
            Form {
                Section {
                    Picker("Unit System", selection: $settings.measurementUnit) {
                        ForEach(MeasurementUnit.allCases, id: \.self) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Weight:")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(settings.measurementUnit.weightUnit)
                                .fontWeight(.medium)
                        }
                        
                        HStack {
                            Text("Volume:")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(settings.measurementUnit.volumeUnit)
                                .fontWeight(.medium)
                        }
                    }
                    .font(.caption)
                } header: {
                    Text("Measurements")
                } footer: {
                    Text("Choose your preferred measurement system. Food weights, drink volumes and body weight are shown in this unit; carbs and protein are always in grams.")
                        .font(.caption)
                }
                
                Section {
                    ForEach(WellbeingKind.allCases) { kind in
                        Toggle(isOn: Binding(
                            get: { wellbeing.isEnabled(kind) },
                            set: { wellbeing.setEnabled($0, for: kind) }
                        )) {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } header: {
                    Text("Well-being")
                } footer: {
                    Text("Kinds you turn off are hidden. Your entries are kept.")
                        .font(.caption)
                }

                Section {
                    Toggle("Morning check-in", isOn: Binding(
                        get: { morningCheckIn.isEnabled },
                        set: { morningCheckIn.setEnabled($0) }
                    ))
                } header: {
                    Text("Morning")
                } footer: {
                    Text("A card at the top of Today until noon: last night and anything missing from yesterday. No notification.")
                        .font(.caption)
                }

                CheckInSettingsSection()

                HealthSettingsSection()

                Section {
                    Toggle("AI features", isOn: $settings.aiFeaturesEnabled)
                } header: {
                    Text("AI features")
                } footer: {
                    Text(aiFooter)
                        .font(.caption)
                }

                Section {
                    SecureField("API key (optional)", text: $settings.usdaAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("USDA Online Search")
                } footer: {
                    Text("Without a key the shared DEMO_KEY is used, which allows only a few searches per hour. Get a free key at fdc.nal.usda.gov.")
                        .font(.caption)
                }
                
                #if DEBUG
                Section {
                    NavigationLink("Scenario Lab") {
                        ScenarioLabView()
                    }
                } header: {
                    Text("Developer")
                }
                #endif
                
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersion)
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Database")
                        Spacer()
                        Text("USDA FoodData Central")
                            .foregroundColor(.secondary)
                            .font(.caption)
                    }
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
    
    private var aiFooter: String {
        let base = "Summaries in plain words and typed quick entry use Apple's model on this device. "
            + "Nothing is sent anywhere."
        guard case .unavailable(let reason) = WellbeingAssistant.system.provider.availability else {
            return base
        }
        return "\(base) \(reason.message) The app works without it."
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
