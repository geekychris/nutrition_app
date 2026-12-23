import SwiftUI

/// Settings for the Apple Health import.
struct HealthSettingsSection: View {
    @EnvironmentObject private var health: HealthImporter

    var body: some View {
        Section {
            if !health.isAvailable {
                Text("Apple Health isn't available on this device; import runs on the iPhone.")
                    .foregroundStyle(.secondary)
            } else if !health.isConnected {
                Button("Connect Apple Health") {
                    Task { await health.connect() }
                }
                errorText
            } else {
                connectedRows
            }
        } header: {
            Text("Apple Health")
        } footer: {
            if health.isAvailable {
                Text("Read only: nothing is written to Apple Health. Change permissions in the Health app, under your profile > Apps.")
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var connectedRows: some View {
        // Through `connect`, which shows no sheet once the user has chosen, but does ask
        // if HealthKit no longer knows the choice (for example after moving to a new phone).
        Button("Import now") {
            Task { await health.connect() }
        }
        .disabled(health.isImporting)

        if health.needsAccessUpdate {
            VStack(alignment: .leading, spacing: 4) {
                Button("Allow stress data from Apple Health") {
                    Task { await health.connect() }
                }
                .buttonStyle(.borderless)
                Text("Adds State of Mind, heart rate variability and resting heart rate, to suggest your stress level.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        HStack {
            Text("Last import")
            Spacer()
            Text(health.lastImport?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                .foregroundStyle(.secondary)
        }

        Picker("Preferred sleep source", selection: preferredSource) {
            Text("Automatic (most detail)").tag("")
            ForEach(health.sleepSources.sorted { $0.value < $1.value }, id: \.key) { source in
                Text(source.value).tag(source.key)
            }
        }

        if health.nothingFound {
            Text("Nothing found; check Health permissions.")
                .foregroundStyle(.secondary)
        }
        errorText
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = health.lastError {
            Text(error)
                .foregroundStyle(.red)
        }
    }

    /// The picker's empty tag stands for automatic.
    private var preferredSource: Binding<String> {
        Binding(
            get: { health.preferredSleepSource ?? "" },
            set: { id in
                health.setPreferredSleepSource(id.isEmpty ? nil : id)
                Task { await health.importNow() }
            })
    }
}
