import SwiftUI
import SwiftData

/// The morning check-in at the top of Today: last night and what is missing from yesterday.
struct MorningCheckInCard: View {
    @ObservedObject var model: MorningCheckInViewModel
    /// Called after "Done" or "Skip".
    let finished: () -> Void

    @ObservedObject private var settings = SettingsManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section("Morning check-in") {
            HStack {
                Text("Good morning")
                    .font(.headline)
                Spacer()
                Button("Skip") {
                    model.skip()
                    finished()
                }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Skip the morning check-in")
            }

            if let night = model.night?.entry {
                lastNight(night)
            }

            if !model.candidates.isEmpty {
                chips
                ForEach(model.candidates.map(\.chip)) { chip in
                    if let draft = model.selected[chip] {
                        adjuster(chip, draft)
                    }
                }
            }

            Button {
                model.done(context: modelContext)
                finished()
            } label: {
                Text("Done")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Last night

    private func lastNight(_ night: SleepEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Slept about \(night.asleepMinutes / 60)h \(night.asleepMinutes % 60)m. How was it?")
                Text(caption(night))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            SleepQualityPicker(selection: model.quality, onPick: { model.quality = $0 })
        }
    }

    private func caption(_ night: SleepEntry) -> String {
        let times = "\(night.start.formatted(date: .omitted, time: .shortened)) to "
            + night.end.formatted(date: .omitted, time: .shortened)
        if !night.sourceName.isEmpty { return "\(times), from \(night.sourceName)" }
        return night.fromUsualTimes == true ? "\(times), your usual times" : times
    }

    // MARK: - Yesterday

    private var chips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Yesterday, anything missing?")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: typeSize.isAccessibilitySize
                      ? [GridItem(.flexible())]
                      : [GridItem(.adaptive(minimum: 140))],
                      alignment: .leading) {
                ForEach(model.candidates.map(\.chip)) { chip in
                    chipButton(chip)
                }
            }
        }
    }

    @ViewBuilder
    private func chipButton(_ chip: MorningChip) -> some View {
        let isOn = model.selected[chip] != nil
        let button = Button {
            model.toggle(chip)
        } label: {
            // Not a Label: in a List row its icon gets the row's style and vanishes on the fill.
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark" : chip.symbol)
                    .accessibilityHidden(true)
                Text(chip.title)
            }
            .frame(maxWidth: .infinity, minHeight: 30)
        }
        .accessibilityLabel("Add \(chip.title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])

        // A styled button, so that it does not take the whole row's taps.
        if isOn {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    // MARK: - Adjusting

    @ViewBuilder
    private func adjuster(_ chip: MorningChip, _ draft: MorningDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch draft {
            case .drink(let drink):
                Text("\(drink.name), \(volume(drink.volumeMl))")
                timePicker(chip, drink.time)
                Stepper("Volume") {
                    setVolume(chip, drink, drink.volumeMl + 25)
                } onDecrement: {
                    setVolume(chip, drink, drink.volumeMl - 25)
                }
                .accessibilityValue(volume(drink.volumeMl))
            case .meal(let meal):
                Text("\(meal.name): \(meal.foods.map(\.name).joined(separator: ", "))")
                timePicker(chip, meal.time)
            case let .activity(kind, minutes, time):
                Text(UsualActivity(kind: kind, minutes: minutes).title)
                timePicker(chip, time)
                Stepper("Minutes") {
                    model.update(chip, .activity(kind: kind, minutes: min(minutes + 5, 1440), time: time))
                } onDecrement: {
                    model.update(chip, .activity(kind: kind, minutes: max(minutes - 5, 5), time: time))
                }
                .accessibilityValue("\(minutes) minutes")
            case .stress(let level):
                Text("Stress: \(StressRules.label(level))")
                HStack {
                    ForEach(1...5, id: \.self) { value in
                        Button {
                            model.update(chip, .stress(level: value))
                        } label: {
                            Text("\(value)")
                                .fontWeight(value == level ? .bold : .regular)
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(value == level ? Color.accentColor.opacity(0.25) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("\(value) of 5, \(StressRules.label(value))")
                        .accessibilityAddTraits(value == level ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func timePicker(_ chip: MorningChip, _ time: Date) -> some View {
        DatePicker("\(chip.title) time",
                   selection: Binding(get: { time }, set: { model.setTime(chip, $0) }),
                   displayedComponents: .hourAndMinute)
    }

    private func setVolume(_ chip: MorningChip, _ drink: MorningDrink, _ volume: Double) {
        var drink = drink
        drink.volumeMl = max(volume, 25)
        model.update(chip, .drink(drink))
    }

    private func volume(_ ml: Double) -> String {
        settings.formatVolumeWithUnit(ml)
    }
}
