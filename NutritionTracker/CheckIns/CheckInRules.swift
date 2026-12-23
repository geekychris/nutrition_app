import Foundation
import SwiftData

enum CheckInInterval: String, CaseIterable {
    case weekly, twoWeeks, monthly

    var title: String {
        switch self {
        case .weekly: return "Every week"
        case .twoWeeks: return "Every 2 weeks"
        case .monthly: return "Every month"
        }
    }
}

/// The values of a stored reading; a card never holds the model object itself.
struct CheckInReading: Hashable {
    let timestamp: Date
    var weightKg: Double?
    var systolic: Int?
    var diastolic: Int?
}

/// One check-in that is due.
struct CheckInPrompt: Hashable, Identifiable {
    let kind: BodyMeasurementKind
    let last: CheckInReading?

    var id: BodyMeasurementKind { kind }
}

/// When a check-in is due, what it accepts and what it stores. Due dates come from
/// the stored readings, so an imported one counts like one typed in.
enum CheckInRules {
    static let kinds: [BodyMeasurementKind] = [.weight, .bloodPressure]

    /// Wide on purpose: they catch typing mistakes and are no judgement of a value.
    static let weightKgRange = 20.0...500.0
    static let systolicRange = 60...260
    static let diastolicRange = 30...160

    // MARK: - Due

    static func dueDay(after last: Date, interval: CheckInInterval, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: last)
        switch interval {
        case .weekly: return calendar.date(byAdding: .day, value: 7, to: start)!
        case .twoWeeks: return calendar.date(byAdding: .day, value: 14, to: start)!
        case .monthly: return calendar.date(byAdding: .month, value: 1, to: start)!
        }
    }

    static func isDue(enabled: Bool, lastReading: Date?, interval: CheckInInterval,
                      snoozedUntil: Date?, now: Date, calendar: Calendar) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard enabled, snoozedUntil.map({ today >= $0 }) ?? true else { return false }
        guard let lastReading else { return true }
        return today >= dueDay(after: lastReading, interval: interval, calendar: calendar)
    }

    /// "Not now" hides a card for 3 days.
    static func snoozeEnd(_ now: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: now))!
    }

    static func isValid(weightKg: Double) -> Bool {
        weightKgRange.contains(weightKg)
    }

    static func isValid(systolic: Int, diastolic: Int) -> Bool {
        systolicRange.contains(systolic) && diastolicRange.contains(diastolic) && systolic > diastolic
    }

    // MARK: - Stored readings

    /// The newest complete reading of a kind up to the end of today. Dismissed ones
    /// do not count; suggested ones do.
    private static func latest(_ kind: BodyMeasurementKind, now: Date, calendar: Calendar,
                               context: ModelContext) throws -> CheckInReading? {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let entries = try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.timestamp < tomorrow },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
        let entry = entries.first { entry in
            guard entry.kind == kind, entry.status != .dismissed else { return false }
            switch kind {
            case .weight: return entry.weightKg != nil
            case .bloodPressure: return entry.systolic != nil && entry.diastolic != nil
            }
        }
        return entry.map {
            CheckInReading(timestamp: $0.timestamp, weightKg: $0.weightKg,
                           systolic: $0.systolic, diastolic: $0.diastolic)
        }
    }

    /// The Today card's data. A check-in is about now, so past days get none.
    static func dayCard(settings: CheckInSettings) -> WellbeingDayCardProvider {
        { day, store, now in
            let calendar = store.calendar
            guard calendar.startOfDay(for: day) == calendar.startOfDay(for: now) else { return .checkIns([]) }
            return .checkIns(try kinds.compactMap { kind in
                guard settings.isEnabled(kind) else { return nil }
                let last = try latest(kind, now: now, calendar: calendar, context: store.context)
                let due = isDue(enabled: true, lastReading: last?.timestamp,
                                interval: settings.interval(for: kind),
                                snoozedUntil: settings.snoozedUntil(kind), now: now, calendar: calendar)
                return due ? CheckInPrompt(kind: kind, last: last) : nil
            })
        }
    }

    // MARK: - Actions

    static func saveWeight(kg: Double, calendar: Calendar = .current) -> WellbeingAction {
        { context, _, now, persist in
            guard isValid(weightKg: kg) else { return }
            try add(BodyMeasurement(kind: .weight, timestamp: now, weightKg: kg),
                    calendar: calendar, context: context, persist: persist)
        }
    }

    static func savePressure(systolic: Int, diastolic: Int,
                             calendar: Calendar = .current) -> WellbeingAction {
        { context, _, now, persist in
            guard isValid(systolic: systolic, diastolic: diastolic) else { return }
            try add(BodyMeasurement(kind: .bloodPressure, timestamp: now,
                                    systolic: systolic, diastolic: diastolic),
                    calendar: calendar, context: context, persist: persist)
        }
    }

    static func snooze(_ kind: BodyMeasurementKind, settings: CheckInSettings,
                       calendar: Calendar = .current) -> WellbeingAction {
        { _, _, now, _ in settings.snooze(kind, now: now, calendar: calendar) }
    }

    private static func add(_ entry: BodyMeasurement, calendar: Calendar, context: ModelContext,
                            persist: (ModelContext) throws -> Void) throws {
        // A second tap on the same card adds nothing.
        if let last = try latest(entry.kind, now: entry.timestamp, calendar: calendar, context: context),
           calendar.isDate(last.timestamp, inSameDayAs: entry.timestamp) {
            return
        }
        context.insert(entry)
        do {
            try persist(context)
        } catch {
            context.delete(entry)
            throw error
        }
    }
}

// MARK: - Drafts

/// What is in the weight card's field. Kilograms are the truth: an untouched draft
/// saves exactly the last reading, whatever unit it is shown in.
struct WeightDraft: Equatable {
    private(set) var kg: Double?
    private(set) var text = ""
    /// What the stepper goes on from while the field holds no number.
    private var lastNumber: Double?

    /// Where the stepper starts when there is no reading to start from.
    private static let seedKg = 70.0

    init(kg: Double?, unit: MeasurementUnit) {
        self.kg = kg
        lastNumber = kg
        render(unit: unit)
    }

    var validKg: Double? {
        kg.flatMap { CheckInRules.isValid(weightKg: $0) ? $0 : nil }
    }

    mutating func type(_ newText: String, unit: MeasurementUnit) {
        // A text field writes back the rounded text it was given.
        guard newText != text else { return }
        text = newText
        kg = Self.number(newText).map(unit.kilograms(fromBodyWeight:))
        if let kg { lastNumber = kg }
    }

    /// One step is 0.1 in the unit shown.
    mutating func step(by steps: Int, unit: MeasurementUnit) {
        let range = CheckInRules.weightKgRange
        let next: Double
        if let lastNumber {
            let shown = (unit.bodyWeight(fromKg: lastNumber) * 10).rounded()
            next = unit.kilograms(fromBodyWeight: (shown + Double(steps)) / 10)
        } else {
            next = Self.seedKg
        }
        kg = min(max(next, range.lowerBound), range.upperBound)
        lastNumber = kg
        render(unit: unit)
    }

    /// Shows the value again, after a step or a change of unit.
    mutating func render(unit: MeasurementUnit) {
        if let kg { text = unit.formatBodyWeight(kg: kg) }
    }

    /// Why Save is off, unless the field is simply empty.
    func problem(unit: MeasurementUnit) -> String? {
        guard !text.isEmpty, validKg == nil else { return nil }
        let range = CheckInRules.weightKgRange
        return "Enter \(unit.formatBodyWeight(kg: range.lowerBound))–"
            + unit.formatBodyWeightWithUnit(kg: range.upperBound)
    }

    /// Digits with either decimal separator.
    private static func number(_ text: String) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard plain.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return Double(plain)
    }
}

/// What is in the blood pressure card's two fields.
struct PressureDraft: Equatable {
    struct Values: Equatable {
        let systolic: Int
        let diastolic: Int
    }

    var systolic: String
    var diastolic: String

    init(systolic: Int?, diastolic: Int?) {
        self.systolic = systolic.map(String.init) ?? ""
        self.diastolic = diastolic.map(String.init) ?? ""
    }

    /// Nil until both make a reading that can be saved.
    var values: Values? {
        guard let high = Int(systolic), let low = Int(diastolic),
              CheckInRules.isValid(systolic: high, diastolic: low) else { return nil }
        return Values(systolic: high, diastolic: low)
    }

    mutating func stepSystolic(by steps: Int) {
        systolic = Self.stepped(systolic, by: steps, seed: 120, range: CheckInRules.systolicRange)
    }

    mutating func stepDiastolic(by steps: Int) {
        diastolic = Self.stepped(diastolic, by: steps, seed: 80, range: CheckInRules.diastolicRange)
    }

    /// Why Save is off, unless a field is simply empty.
    var problem: String? {
        func isOutside(_ text: String, _ range: ClosedRange<Int>) -> Bool {
            !text.isEmpty && !(Int(text).map(range.contains) ?? false)
        }
        let systolicRange = CheckInRules.systolicRange
        let diastolicRange = CheckInRules.diastolicRange
        if isOutside(systolic, systolicRange) || isOutside(diastolic, diastolicRange) {
            return "Systolic \(systolicRange.lowerBound)–\(systolicRange.upperBound), "
                + "diastolic \(diastolicRange.lowerBound)–\(diastolicRange.upperBound) mmHg"
        }
        guard !systolic.isEmpty, !diastolic.isEmpty, values == nil else { return nil }
        return "Systolic must be higher than diastolic"
    }

    private static func stepped(_ text: String, by steps: Int, seed: Int, range: ClosedRange<Int>) -> String {
        guard let value = Int(text) else { return String(seed) }
        return String(min(max(value + steps, range.lowerBound), range.upperBound))
    }
}
