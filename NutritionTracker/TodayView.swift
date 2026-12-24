import SwiftUI
import SwiftData

/// The day at a glance: suggestions to accept, quick add, and what is logged.
struct TodayView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var syncMonitor: SyncMonitor
    @EnvironmentObject private var health: HealthImporter
    @ObservedObject private var wellbeingSettings = WellbeingSettings.shared
    @ObservedObject private var settings = SettingsManager.shared
    @StateObject private var model = TodayViewModel(
        registeredKinds: WellbeingRegistry.standard.registeredKinds,
        offers: WellbeingRegistry.standard.offers,
        dayCards: WellbeingRegistry.standard.dayCards,
        withoutQuickAdd: WellbeingRegistry.standard.withoutQuickAdd,
        withoutEditor: WellbeingRegistry.standard.withoutEditor)
    @State private var editor: EditorSheet?
    @State private var comparison: DayDifferenceView.Request?
    @StateObject private var quickEntry = QuickEntryModel()
    @StateObject private var morning = MorningCheckInViewModel()
    @ObservedObject private var morningSettings = MorningCheckInSettings.shared

    private let registry = WellbeingRegistry.standard

    private struct EditorSheet: Identifiable {
        let id = UUID()
        let kind: WellbeingKind
        let request: WellbeingEditorRequest
    }

    var body: some View {
        NavigationStack {
            List {
                if showsMorning {
                    MorningCheckInCard(model: morning, finished: reload)
                }

                Section {
                    dayHeader
                    comparisonButtons
                }

                if health.showsNothingFound {
                    Text("Nothing found in Apple Health; check Health permissions.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if !model.suggestions.isEmpty || !model.offers.isEmpty {
                    Section("Suggestions") {
                        ForEach(model.suggestions) { item in
                            suggestionCard(item)
                        }
                        ForEach(model.offers) { item in
                            suggestionCard(item, isOffer: true)
                        }
                        if model.showsConfirmAll {
                            Button {
                                model.confirmAll()
                            } label: {
                                Text("Confirm all")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("Confirm all suggestions")
                        }
                    }
                }

                ForEach(model.dayCards) { item in
                    registry[item.kind]?.dayCard?(dayCardContext(item))
                }

                if quickEntry.assistant.canQuickEnter {
                    QuickEntrySection(model: quickEntry, day: model.day,
                                      unit: settings.measurementUnit, added: reload)
                }

                if !model.quickAddKinds.isEmpty {
                    Section("Quick add") {
                        quickAddRow
                    }
                }

                if !loggedRows.isEmpty || model.mealTotal != nil {
                    Section("Day so far") {
                        ForEach(loggedRows) { item in
                            confirmedRow(item)
                        }
                        if let total = model.mealTotal {
                            mealTotalRow(total)
                        }
                    }
                }

                if model.isEmpty && !showsMorning {
                    Text("Nothing here yet, and that's fine.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Today")
            .refreshable {
                await health.importNow()
                reload()
            }
        }
        .sheet(item: $editor, onDismiss: reload) { sheet in
            registry[sheet.kind]?.editor?(sheet.request)
        }
        .sheet(item: $comparison) { request in
            DayDifferenceView(request: request)
        }
        .alert("Something went wrong", isPresented: errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? morning.errorMessage ?? "")
        }
        .onAppear(perform: reload)
        .onChange(of: model.day) { quickEntry.reset() }
        .onChange(of: model.revision) { reloadMorning() }
        .onChange(of: morningSettings.isEnabled) { reload() }
        .onChange(of: syncMonitor.refreshTrigger) { reload() }
        .onChange(of: health.completedImports) { reload() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)) { _ in reload() }
    }

    private func reload() {
        model.reload(context: modelContext)
    }

    private var isToday: Bool { Calendar.current.isDateInToday(model.day) }

    private var showsMorning: Bool { isToday && morning.isShown }

    /// Runs after every reload of the screen, so the card follows changes made on it.
    private func reloadMorning() {
        morning.reload(context: modelContext)
        model.claimedNight = isToday ? morning.claimedNight : nil
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil || morning.errorMessage != nil },
                set: {
                    if !$0 {
                        model.errorMessage = nil
                        morning.errorMessage = nil
                    }
                })
    }

    // MARK: - Day header

    private var dayHeader: some View {
        HStack {
            Button {
                model.goToPreviousDay()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Previous day")

            Text(dayTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            Button {
                model.goToNextDay()
            } label: {
                Image(systemName: "chevron.right")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(!model.canGoForward)
            .accessibilityLabel("Next day")
        }
    }

    private var dayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(model.day) { return "Today" }
        if calendar.isDateInYesterday(model.day) { return "Yesterday" }
        return model.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: - What was different

    @ViewBuilder
    private var comparisonButtons: some View {
        Button("What was different about this day?") {
            comparison = DayDifferenceView.Request(day: model.day, isNight: false)
        }
        if let night = mainSleep {
            Button("What was different before this night?") {
                let day = InsightDays.factorDay(ofSleepStart: night.start, calendar: .current)
                comparison = DayDifferenceView.Request(day: day, isNight: true)
            }
        }
    }

    /// The shown day's confirmed night; naps do not count.
    private var mainSleep: SleepEntry? {
        model.confirmed
            .compactMap { $0.entry as? SleepEntry }
            .filter { $0.asleepMinutes >= InsightDays.minimumMainSleep }
            .max { $0.asleepMinutes < $1.asleepMinutes }
    }

    // MARK: - Suggestions

    private func suggestionCard(_ item: WellbeingItem, isOffer: Bool = false) -> some View {
        let name = "\(item.kind.title), \(summary(of: item))"
        return VStack(alignment: .leading, spacing: 12) {
            if let card = registry[item.kind]?.card {
                card(WellbeingCardContext(entry: item.entry,
                                          confirmWithQuality: { model.confirm(item, quality: $0) },
                                          replaces: model.replaced(by: item)))
            } else {
                entryContent(item)
                    .accessibilityElement(children: .combine)
            }

            ViewThatFits(in: .horizontal) {
                HStack { cardButtons(item, name: name, isOffer: isOffer) }
                VStack(alignment: .leading) { cardButtons(item, name: name, isOffer: isOffer) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func cardButtons(_ item: WellbeingItem, name: String, isOffer: Bool) -> some View {
        if model.replaced(by: item) != nil {
            Button("Replace") { model.confirm(item) }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Replace with \(name)")
            Button("Keep mine") { model.dismiss(item) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Keep my night, dismiss \(name)")
        } else {
            confirmButtons(item, name: name, isOffer: isOffer)
        }
    }

    @ViewBuilder
    private func confirmButtons(_ item: WellbeingItem, name: String, isOffer: Bool) -> some View {
        Button("Confirm") {
            if isOffer {
                model.accept(item)
            } else {
                model.confirm(item)
            }
        }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Confirm \(name)")
        if model.canEdit(item.kind) {
            // A draft is not stored, so adjusting it means adding an entry.
            Button(isOffer ? "Adjust" : "Edit") {
                if isOffer {
                    editor = EditorSheet(kind: item.kind, request: .add(day: model.day))
                } else {
                    edit(item)
                }
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("\(isOffer ? "Adjust" : "Edit") \(name)")
        }
        if !isOffer {
            Button("Dismiss") { model.dismiss(item) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Dismiss \(name)")
        }
    }

    // MARK: - Day cards

    private func dayCardContext(_ item: WellbeingDayCardItem) -> WellbeingDayCardContext {
        WellbeingDayCardContext(
            day: model.day,
            content: item.card,
            items: model.items(of: item.kind),
            perform: { model.perform($0) },
            edit: { editor = EditorSheet(kind: item.kind, request: $0) },
            delete: { model.delete($0) })
    }

    // MARK: - Quick add

    private var quickAddRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack { quickAddButtons }
            VStack(alignment: .leading) { quickAddButtons }
        }
    }

    private var quickAddButtons: some View {
        ForEach(model.quickAddKinds) { kind in
            Button {
                editor = EditorSheet(kind: kind, request: .add(day: model.day))
            } label: {
                QuickAddLabel(kind: kind)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Add \(kind.title)")
        }
    }

    // MARK: - Day so far

    /// The day's one sunlight value is shown in its own card instead.
    private var loggedRows: [WellbeingItem] {
        model.confirmed.filter { $0.kind != .sunlight }
    }

    private func confirmedRow(_ item: WellbeingItem) -> some View {
        Group {
            if model.canEdit(item.kind) {
                Button {
                    edit(item)
                } label: {
                    entryContent(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(editRowLabel(item))
            } else {
                entryContent(item)
                    .accessibilityElement(children: .combine)
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                model.delete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// The label replaces the row's content, so it has to repeat the source too.
    private func editRowLabel(_ item: WellbeingItem) -> String {
        let source = item.entry.sourceName.isEmpty ? "" : ", from \(item.entry.sourceName)"
        return "Edit \(item.kind.title), \(summary(of: item))\(source)"
    }

    private func mealTotalRow(_ total: NutritionInfo) -> some View {
        let title = model.mealCount == 1 ? "1 meal" : "\(model.mealCount) meals"
        let values = String(format: "C %.0fg · P %.0fg · %.0f kcal",
                            total.carbohydrates, total.protein, total.calories)
        return ViewThatFits(in: .horizontal) {
            HStack {
                Label(title, systemImage: "fork.knife")
                Spacer()
                Text(values).monospacedDigit()
            }
            VStack(alignment: .leading) {
                Label(title, systemImage: "fork.knife")
                Text(values).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Shared

    private func entryContent(_ item: WellbeingItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: item.kind.symbol)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind.title)
                    .font(.headline)
                Text(summary(of: item))
                if !item.entry.sourceName.isEmpty {
                    Text("From \(item.entry.sourceName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func summary(of item: WellbeingItem) -> String {
        WellbeingKind.summary(of: item.entry, unit: settings.measurementUnit)
    }

    private func edit(_ item: WellbeingItem) {
        editor = EditorSheet(kind: item.kind, request: .edit(item.entry))
    }
}
