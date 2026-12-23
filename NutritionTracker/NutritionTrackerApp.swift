import SwiftUI
import SwiftData

@main
struct NutritionTrackerApp: App {
    let modelContainer: ModelContainer
    @StateObject private var syncMonitor = SyncMonitor()
    @StateObject private var healthImporter: HealthImporter
    
    init() {
        let container: ModelContainer
        do {
            // Meals (CloudKit) and well-being (local only) live in separate stores
            #if DEBUG
            // UI tests: an in-memory store and an empty drink library, so real data is untouched.
            if ProcessInfo.processInfo.arguments.contains("-uiTesting") {
                let suite = "uiTesting"
                UserDefaults().removePersistentDomain(forName: suite)
                DrinkLibrary.shared = DrinkLibrary(defaults: UserDefaults(suiteName: suite) ?? .standard)
                container = try WellbeingContainerFactory.make(inMemory: true)
            } else {
                container = try WellbeingContainerFactory.make()
            }
            #else
            container = try WellbeingContainerFactory.make()
            #endif
        } catch {
            fatalError("Could not initialize ModelContainer: \(error)")
        }
        modelContainer = container
        // Always the real container: Apple Health data never reaches a Scenario Lab store.
        _healthImporter = StateObject(wrappedValue: HealthImporter(source: HealthKitDataSource(),
                                                                   container: container))
    }
    
    var body: some Scene {
        #if DEBUG
        // The Scenario Lab can swap the container, so the root view applies it.
        WindowGroup {
            ScenarioRootView(realContainer: modelContainer)
                .modifier(HealthImportTriggers(importer: healthImporter))
                .environmentObject(syncMonitor)
                .environmentObject(healthImporter)
        }
        #else
        WindowGroup {
            ContentView()
                .modifier(HealthImportTriggers(importer: healthImporter))
                .environmentObject(syncMonitor)
                .environmentObject(healthImporter)
                .onAppear {
                    syncMonitor.startMonitoring(modelContainer: modelContainer)
                }
                .onDisappear {
                    syncMonitor.stopMonitoring()
                }
        }
        .modelContainer(modelContainer)
        #endif
    }
}

/// Imports from Apple Health on launch and on return to the foreground.
/// Does nothing until the user has connected it in Settings.
private struct HealthImportTriggers: ViewModifier {
    let importer: HealthImporter
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { await importer.importNow() }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    Task { await importer.importNow() }
                }
            }
    }
}
