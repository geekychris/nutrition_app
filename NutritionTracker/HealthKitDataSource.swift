import Foundation
import HealthKit

/// Read-only access to Apple Health. Nothing is ever written to it.
struct HealthKitDataSource: HealthDataSource {
    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// The blood pressure correlation type must never be listed here: asking for it
    /// raises an exception. Its two quantity types are requested instead.
    /// Steps are context for later use; nothing queries them yet.
    static let readTypes: Set<HKObjectType> = [
        HKCategoryType(.sleepAnalysis),
        HKObjectType.workoutType(),
        HKQuantityType(.stepCount),
        HKQuantityType(.timeInDaylight),
        HKQuantityType(.bodyMass),
        HKQuantityType(.bloodPressureSystolic),
        HKQuantityType(.bloodPressureDiastolic),
        HKObjectType.stateOfMindType(),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.restingHeartRate)
    ]

    func requestReadAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    func samples(from: Date, to: Date, calendar: Calendar) async throws -> HealthSamples {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        var result = HealthSamples()

        let sleep = try await fetch(.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate))
        result.sleep = sleep.compactMap { sample in
            guard let stage = Self.stage(forCategoryValue: sample.value) else { return nil }
            let source = sample.sourceRevision.source
            return SleepSample(start: sample.startDate, end: sample.endDate, stage: stage,
                               sourceID: source.bundleIdentifier, sourceName: source.name)
        }

        result.workouts = try await fetch(.workout(predicate)).map { workout in
            let source = workout.sourceRevision.source
            return WorkoutSample(uuid: workout.uuid, start: workout.startDate, end: workout.endDate,
                                 durationSeconds: workout.duration,
                                 kind: Self.kind(for: workout.workoutActivityType),
                                 sourceID: source.bundleIdentifier, sourceName: source.name)
        }

        result.weights = try await quantities(.bodyMass, predicate).map { sample in
            WeightSample(uuid: sample.uuid, date: sample.startDate,
                         kg: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)),
                         sourceName: sample.sourceRevision.source.name)
        }

        for (identifier, isSystolic) in [(HKQuantityTypeIdentifier.bloodPressureSystolic, true),
                                         (.bloodPressureDiastolic, false)] {
            result.pressures += try await quantities(identifier, predicate).map { sample in
                let source = sample.sourceRevision.source
                return PressureSample(uuid: sample.uuid, date: sample.startDate,
                                      mmHg: sample.quantity.doubleValue(for: .millimeterOfMercury()),
                                      isSystolic: isSystolic,
                                      sourceID: source.bundleIdentifier, sourceName: source.name)
            }
        }

        result.daylight = try await daylight(from: from, to: to, predicate: predicate, calendar: calendar)
        return result
    }

    func stressSignals(from: Date, to: Date, calendar: Calendar) async throws -> StressSignals {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        var result = StressSignals()
        result.moods = try await fetch(.stateOfMind(predicate)).map {
            Self.mood(from: $0, sourceName: $0.sourceRevision.source.name)
        }
        result.hrv = try await dailyMeans(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli),
                                          from: from, to: to, predicate: predicate, calendar: calendar)
        result.restingHeartRate = try await dailyMeans(.restingHeartRate,
                                                       unit: .count().unitDivided(by: .minute()),
                                                       from: from, to: to, predicate: predicate,
                                                       calendar: calendar)
        return result
    }

    private func dailyMeans(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date,
                            predicate: NSPredicate, calendar: Calendar) async throws -> [DailyReading] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(identifier), predicate: predicate),
            options: .discreteAverage,
            anchorDate: calendar.startOfDay(for: from),
            intervalComponents: DateComponents(day: 1))
        do {
            let collection = try await query.result(for: store)
            var readings: [DailyReading] = []
            collection.enumerateStatistics(from: from, to: to) { statistics, _ in
                if let mean = statistics.averageQuantity() {
                    readings.append(DailyReading(day: statistics.startDate, value: mean.doubleValue(for: unit)))
                }
            }
            return readings
        } catch let error as HKError where error.code == .errorNoData {
            return []
        }
    }

    private func fetch<S: HKSample>(_ predicate: HKSamplePredicate<S>) async throws -> [S] {
        let query = HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [])
        do {
            return try await query.result(for: store)
        } catch let error as HKError where error.code == .errorNoData {
            return []
        }
    }

    private func quantities(_ identifier: HKQuantityTypeIdentifier,
                            _ predicate: NSPredicate) async throws -> [HKQuantitySample] {
        try await fetch(.quantitySample(type: HKQuantityType(identifier), predicate: predicate))
    }

    /// Daily sums: HealthKit merges sources that overlap, so nothing is counted twice.
    private func daylight(from: Date, to: Date, predicate: NSPredicate,
                          calendar: Calendar) async throws -> [DaylightTotal] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.timeInDaylight), predicate: predicate),
            options: .cumulativeSum,
            anchorDate: calendar.startOfDay(for: from),
            intervalComponents: DateComponents(day: 1))
        do {
            let collection = try await query.result(for: store)
            var totals: [DaylightTotal] = []
            collection.enumerateStatistics(from: from, to: to) { statistics, _ in
                if let sum = statistics.sumQuantity() {
                    totals.append(DaylightTotal(day: statistics.startDate,
                                                minutes: sum.doubleValue(for: .minute())))
                }
            }
            return totals
        } catch let error as HKError where error.code == .errorNoData {
            return []
        }
    }

    // MARK: - Type mapping

    static func stage(forCategoryValue value: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: return .inBed
        case .awake: return .awake
        case .asleepUnspecified: return .asleepUnspecified
        case .asleepCore: return .core
        case .asleepDeep: return .deep
        case .asleepREM: return .rem
        default: return nil
        }
    }

    static func mood(from sample: HKStateOfMind, sourceName: String) -> MoodSample {
        let labels = sample.labels.compactMap { label -> MoodLabel? in
            switch label {
            case .stressed: return .stressed
            case .anxious: return .anxious
            case .overwhelmed: return .overwhelmed
            case .worried: return .worried
            default: return nil
            }
        }
        return MoodSample(uuid: sample.uuid, date: sample.startDate, valence: sample.valence,
                          labels: Set(labels), isDailyMood: sample.kind == .dailyMood, sourceName: sourceName)
    }

    static func kind(for type: HKWorkoutActivityType) -> ActivityKind {
        switch type {
        case .walking, .hiking: return .walk
        case .running: return .run
        case .cycling: return .cycle
        case .traditionalStrengthTraining, .functionalStrengthTraining: return .strength
        case .swimming: return .swim
        case .yoga: return .yoga
        default: return .other
        }
    }
}
