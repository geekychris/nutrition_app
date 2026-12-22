#if DEBUG
import SwiftUI
import SwiftData

/// The debug build's root: the app over the user's data, or over a Lab scenario with a banner.
struct ScenarioRootView: View {
    let realContainer: ModelContainer
    @EnvironmentObject private var syncMonitor: SyncMonitor
    @StateObject private var session = ScenarioSession()

    var body: some View {
        VStack(spacing: 0) {
            if let loaded = session.loaded {
                banner(loaded.scenario.name)
            }
            ContentView()
                .modelContainer(session.activeContainer(real: realContainer))
                // Rebuilds every query and state, so nothing from one store survives into another.
                .id(session.loaded?.id)
        }
        .environmentObject(session)
        .onAppear {
            if session.loaded == nil {
                syncMonitor.startMonitoring(modelContainer: realContainer)
            }
        }
        .onChange(of: session.loaded?.id) { _, id in
            // Sync monitoring is for CloudKit, which the Lab does not use.
            if id == nil {
                syncMonitor.startMonitoring(modelContainer: realContainer)
            } else {
                syncMonitor.stopMonitoring()
            }
        }
        .onDisappear {
            syncMonitor.stopMonitoring()
        }
    }

    private func banner(_ name: String) -> some View {
        HStack {
            Label("Test data: \(name)", systemImage: "testtube.2")
                .font(.subheadline.bold())
                .lineLimit(2)
            Spacer()
            Button {
                session.leave()
            } label: {
                // Set here: the banner's black text would otherwise be black on black.
                Text("Back to my data").foregroundStyle(.white)
            }
            .buttonStyle(.borderedProminent)
            .tint(.black)
        }
        .foregroundStyle(.black)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.yellow)
    }
}
#endif
