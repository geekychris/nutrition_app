import SwiftUI
import Charts
import SwiftData

struct SummaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var meals: [Meal]
    @EnvironmentObject var syncMonitor: SyncMonitor
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject private var wellbeingSettings = WellbeingSettings.shared
    
    @ObservedObject private var checkIns = CheckInSettings.shared

    private var dataManager: DataManager {
        DataManager(modelContext: modelContext)
    }
    @State private var selectedTimeframe: Timeframe = .daily
    
    enum Timeframe: String, CaseIterable {
        case daily = "Daily"
        case weekly = "Weekly"
        case sleep = "Sleep"
        case activity = "Activity"
        case sunlight = "Sunlight"
        case stress = "Stress"
        case body = "Body"

        /// The well-being kind the view shows; nil for the meal views.
        var kind: WellbeingKind? {
            switch self {
            case .daily, .weekly: return nil
            case .sleep: return .sleep
            case .activity: return .activity
            case .sunlight: return .sunlight
            case .stress: return .stress
            case .body: return .body
            }
        }
    }
    
    var body: some View {
        NavigationView {
            ZStack {
                // Hidden view that triggers refresh when sync occurs
                EmptyView().id(syncMonitor.refreshTrigger)
                
                VStack(spacing: 20) {
                    timeframePicker
                        .padding()
                    
                    ScrollView {
                        switch selectedTimeframe {
                        case .daily:
                            dailyView
                        case .weekly:
                            weeklyView
                        case .sleep:
                            SleepHistoryView()
                        case .activity:
                            ActivityHistoryView()
                        case .sunlight:
                            SunlightHistoryView()
                        case .stress:
                            StressHistoryView()
                        case .body:
                            BodyHistoryView()
                        }
                    }
                }
            }
            .navigationTitle("Summary")
            .onChange(of: timeframes) { _, shown in
                if !shown.contains(selectedTimeframe) { selectedTimeframe = .daily }
            }
        }
        .navigationViewStyle(.stack)
    }
    
    private var timeframes: [Timeframe] {
        Timeframe.allCases.filter { timeframe in
            // Body is only offered to those who turned a check-in on.
            if timeframe == .body && !checkIns.anyEnabled { return false }
            return timeframe.kind.map(wellbeingSettings.isEnabled) ?? true
        }
    }

    /// More than six segments are cut short on an iPhone.
    @ViewBuilder
    private var timeframePicker: some View {
        let picker = Picker("Timeframe", selection: $selectedTimeframe) {
            ForEach(timeframes, id: \.self) { timeframe in
                Text(timeframe.rawValue).tag(timeframe)
            }
        }
        if timeframes.count > 6 {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var dailyView: some View {
        VStack(spacing: 16) {
            let summaries = dataManager.getDailySummaries(meals: meals)
            
            if summaries.isEmpty {
                Text("No meals recorded yet")
                    .foregroundColor(.secondary)
                    .padding()
            } else {
                // Chart for last 7 days
                let lastWeek = lastSevenDays(summaries)
                if lastWeek.contains(where: { $0.calories > 0 }) {
                    VStack(alignment: .leading) {
                        Text("Last 7 Days")
                            .font(.headline)
                            .padding(.horizontal)
                        
                        Chart {
                            ForEach(lastWeek, id: \.date) { day in
                                BarMark(
                                    x: .value("Date", day.date, unit: .day),
                                    y: .value("Calories", day.calories)
                                )
                                .foregroundStyle(.blue)
                            }
                        }
                        .frame(height: 200)
                        .padding()
                    }
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(10)
                    .padding(.horizontal)
                }
                
                // Daily breakdown
                ForEach(summaries) { summary in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(summary.dateString)
                            .font(.headline)
                        
                        HStack(spacing: 30) {
                            VStack(alignment: .leading) {
                                Text("Carbs")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(settings.formatNutritionalWeight(summary.totalNutrition.carbohydrates)) \(settings.nutritionalWeightUnit)")
                                    .font(.title3)
                                    .bold()
                            }
                            
                            VStack(alignment: .leading) {
                                Text("Protein")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(settings.formatNutritionalWeight(summary.totalNutrition.protein)) \(settings.nutritionalWeightUnit)")
                                    .font(.title3)
                                    .bold()
                            }
                            
                            VStack(alignment: .leading) {
                                Text("Calories")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(summary.totalNutrition.calories, specifier: "%.0f")")
                                    .font(.title3)
                                    .bold()
                            }
                        }
                        
                        if summary.totalCaffeineMg > 0 {
                            Text("Caffeine \(summary.totalCaffeineMg, specifier: "%.0f") mg")
                                .font(.caption)
                        }
                        
                        Text("\(summary.meals.count) meal\(summary.meals.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(10)
                    .padding(.horizontal)
                }
            }
        }
    }
    
    private var weeklyView: some View {
        VStack(spacing: 16) {
            let weeklySummaries = dataManager.getWeeklySummaries(meals: meals)
            
            if weeklySummaries.isEmpty {
                Text("No meals recorded yet")
                    .foregroundColor(.secondary)
                    .padding()
            } else {
                // Chart
                VStack(alignment: .leading) {
                    Text("Weekly Trends")
                        .font(.headline)
                        .padding(.horizontal)
                    
                    Chart {
                        ForEach(weeklySummaries, id: \.weekStart) { summary in
                            LineMark(
                                x: .value("Week", summary.weekStart, unit: .weekOfYear),
                                y: .value("Calories", summary.nutrition.calories)
                            )
                            .foregroundStyle(.blue)
                            .symbol(Circle())
                        }
                    }
                    .frame(height: 200)
                    .padding()
                }
                .background(Color.gray.opacity(0.1))
                .cornerRadius(10)
                .padding(.horizontal)
                
                // Weekly breakdown
                ForEach(weeklySummaries, id: \.weekStart) { summary in
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Week of \(summary.weekStart, style: .date)")
                            .font(.headline)
                        
                        HStack(spacing: 30) {
                            VStack(alignment: .leading) {
                                Text("Carbs")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(settings.formatNutritionalWeight(summary.nutrition.carbohydrates)) \(settings.nutritionalWeightUnit)")
                                    .font(.title3)
                                    .bold()
                            }
                            
                            VStack(alignment: .leading) {
                                Text("Protein")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(settings.formatNutritionalWeight(summary.nutrition.protein)) \(settings.nutritionalWeightUnit)")
                                    .font(.title3)
                                    .bold()
                            }
                            
                            VStack(alignment: .leading) {
                                Text("Calories")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("\(summary.nutrition.calories, specifier: "%.0f")")
                                    .font(.title3)
                                    .bold()
                            }
                        }
                    }
                    .padding()
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(10)
                    .padding(.horizontal)
                }
            }
        }
    }
    
    /// Calories for each of the last 7 calendar days (including today), zero-filled.
    private func lastSevenDays(_ summaries: [DailySummary]) -> [(date: Date, calories: Double)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let byDay = Dictionary(uniqueKeysWithValues: summaries.map { ($0.date, $0.totalNutrition.calories) })
        return (0..<7).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { ($0, byDay[$0] ?? 0) }
        }
    }
}
