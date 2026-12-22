import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            TodayView()
                .tabItem {
                    Label("Today", systemImage: "calendar")
                }

            MealsListView()
                .tabItem {
                    Label("Meals", systemImage: "fork.knife")
                }
            
            SummaryView()
                .tabItem {
                    Label("Summary", systemImage: "chart.bar")
                }

            InsightsView()
                .tabItem {
                    Label("Insights", systemImage: "lightbulb")
                }
            
            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gear")
                }
        }
    }
}
