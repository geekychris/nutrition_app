import SwiftUI
import SwiftData

@main
struct NutritionTrackerApp: App {
    let modelContainer: ModelContainer
    @StateObject private var syncMonitor = SyncMonitor()
    
    init() {
        do {
            // Meals (CloudKit) and well-being (local only) live in separate stores
            modelContainer = try WellbeingContainerFactory.make()
        } catch {
            fatalError("Could not initialize ModelContainer: \(error)")
        }
    }
    
    var body: some Scene {
        #if DEBUG
        // The Scenario Lab can swap the container, so the root view applies it.
        WindowGroup {
            ScenarioRootView(realContainer: modelContainer)
                .environmentObject(syncMonitor)
        }
        #else
        WindowGroup {
            ContentView()
                .environmentObject(syncMonitor)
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
