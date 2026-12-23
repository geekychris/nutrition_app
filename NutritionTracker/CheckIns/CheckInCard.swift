import SwiftUI

/// The check-ins that are due: each starts from the last reading.
struct CheckInCard: View {
    let context: WellbeingDayCardContext

    var body: some View {
        if case .checkIns(let prompts) = context.content, !prompts.isEmpty {
            Section("Check-in") {
                ForEach(prompts) { prompt in
                    // A newer reading starts a new draft.
                    row(prompt).id(prompt)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ prompt: CheckInPrompt) -> some View {
        switch prompt.kind {
        case .weight:
            WeightCheckInRow(last: prompt.last, context: context)
        case .bloodPressure:
            PressureCheckInRow(last: prompt.last, context: context)
        }
    }
}

private struct WeightCheckInRow: View {
    let context: WellbeingDayCardContext
    @ObservedObject private var settings = SettingsManager.shared
    @State private var draft: WeightDraft
    @FocusState private var focused: Bool

    init(last: CheckInReading?, context: WellbeingDayCardContext) {
        self.context = context
        _draft = State(initialValue: WeightDraft(kg: last?.weightKg,
                                                 unit: SettingsManager.shared.measurementUnit))
    }

    private var unit: MeasurementUnit { settings.measurementUnit }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CheckInField(
                title: "Weight",
                unit: unit.bodyWeightUnit,
                text: Binding(get: { draft.text }, set: { draft.type($0, unit: unit) }),
                keyboard: .decimalPad,
                step: { draft.step(by: $0, unit: unit) })
                .focused($focused)

            CheckInFooter(
                name: "weight",
                problem: draft.problem(unit: unit),
                canSave: draft.validKg != nil,
                save: {
                    guard let kg = draft.validKg else { return }
                    focused = false
                    context.perform(CheckInRules.saveWeight(kg: kg))
                },
                notNow: {
                    focused = false
                    context.perform(CheckInRules.snooze(.weight, settings: .shared))
                })
        }
        .padding(.vertical, 4)
        .onChange(of: settings.measurementUnit) { draft.render(unit: unit) }
        .toolbar {
            // Number pads have no return key. Only the focused row adds the button.
            ToolbarItemGroup(placement: .keyboard) {
                if focused {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
        }
    }
}

private struct PressureCheckInRow: View {
    private enum Field { case systolic, diastolic }

    let context: WellbeingDayCardContext
    @State private var draft: PressureDraft
    @FocusState private var focused: Field?

    init(last: CheckInReading?, context: WellbeingDayCardContext) {
        self.context = context
        _draft = State(initialValue: PressureDraft(systolic: last?.systolic, diastolic: last?.diastolic))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Blood pressure")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            CheckInField(title: "Systolic", unit: "mmHg", text: $draft.systolic,
                         keyboard: .numberPad, step: { draft.stepSystolic(by: $0) })
                .focused($focused, equals: .systolic)
            CheckInField(title: "Diastolic", unit: "mmHg", text: $draft.diastolic,
                         keyboard: .numberPad, step: { draft.stepDiastolic(by: $0) })
                .focused($focused, equals: .diastolic)

            CheckInFooter(
                name: "blood pressure",
                problem: draft.problem,
                canSave: draft.values != nil,
                save: {
                    guard let values = draft.values else { return }
                    focused = nil
                    context.perform(CheckInRules.savePressure(systolic: values.systolic,
                                                              diastolic: values.diastolic))
                },
                notNow: {
                    focused = nil
                    context.perform(CheckInRules.snooze(.bloodPressure, settings: .shared))
                })
        }
        .padding(.vertical, 4)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focused != nil {
                    Spacer()
                    Button("Done") { focused = nil }
                }
            }
        }
    }
}

/// A labelled number with a stepper; stacked at accessibility text sizes.
private struct CheckInField: View {
    let title: String
    let unit: String
    @Binding var text: String
    let keyboard: UIKeyboardType
    let step: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // A layout, not two branches, so the field keeps its focus.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
        layout {
            Text(title)
                .accessibilityHidden(true)
            HStack {
                TextField("—", text: $text)
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(title) in \(unit)")
                Text(unit)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Stepper(title, onIncrement: { step(1) }, onDecrement: { step(-1) })
                .labelsHidden()
                .accessibilityValue(text.isEmpty ? "Empty" : "\(text) \(unit)")
        }
    }
}

private struct CheckInFooter: View {
    let name: String
    let problem: String?
    let canSave: Bool
    let save: () -> Void
    let notNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack(alignment: .leading) { buttons }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Save", action: save)
            .buttonStyle(.borderedProminent)
            .disabled(!canSave)
            .accessibilityLabel("Save \(name)")
        Button("Not now", action: notNow)
            .buttonStyle(.bordered)
            .accessibilityLabel("Not now, hide the \(name) check-in for 3 days")
    }
}
