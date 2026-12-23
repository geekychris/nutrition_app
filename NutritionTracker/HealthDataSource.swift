import Foundation

// What the import reads from Apple Health, as plain values, so that the mapping
// and the tests need no HealthKit store.

enum SleepStage: Equatable {
    case inBed, awake, asleepUnspecified, core, deep, rem

    var isAsleep: Bool { self != .inBed && self != .awake }
}

struct SleepSample {
    var start: Date
    var end: Date
    var stage: SleepStage
    var sourceID: String
    var sourceName: String
}

struct WorkoutSample {
    var uuid: UUID
    var start: Date
    var end: Date
    /// Active time, without pauses.
    var durationSeconds: TimeInterval
    var kind: ActivityKind
    var sourceID: String
    var sourceName: String
}

/// One day's time in daylight, already merged across sources.
struct DaylightTotal {
    var day: Date
    var minutes: Double
}

struct WeightSample {
    var uuid: UUID
    var date: Date
    var kg: Double
    var sourceName: String
}

/// One half of a blood pressure reading.
struct PressureSample {
    var uuid: UUID
    var date: Date
    var mmHg: Double
    var isSystolic: Bool
    var sourceID: String
    var sourceName: String
}

struct HealthSamples {
    var sleep: [SleepSample] = []
    var workouts: [WorkoutSample] = []
    var daylight: [DaylightTotal] = []
    var weights: [WeightSample] = []
    var pressures: [PressureSample] = []

    var isEmpty: Bool {
        sleep.isEmpty && workouts.isEmpty && daylight.isEmpty && weights.isEmpty && pressures.isEmpty
    }
}

/// The State of Mind labels that speak of stress; the others are not read.
enum MoodLabel: CaseIterable {
    case stressed, anxious, overwhelmed, worried
}

/// One State of Mind log.
struct MoodSample {
    var uuid: UUID
    var date: Date
    /// -1 (very unpleasant) to 1 (very pleasant).
    var valence: Double
    var labels: Set<MoodLabel>
    /// How the whole day felt, as opposed to one moment.
    var isDailyMood: Bool
    var sourceName: String
}

/// One day's mean of a measurement, already merged across sources.
struct DailyReading {
    var day: Date
    var value: Double
}

/// What a stress suggestion is made from. Nothing of it is stored.
struct StressSignals {
    var moods: [MoodSample] = []
    /// Heart-rate variability (SDNN) in milliseconds.
    var hrv: [DailyReading] = []
    /// Resting heart rate in beats per minute.
    var restingHeartRate: [DailyReading] = []

    var isEmpty: Bool { moods.isEmpty && hrv.isEmpty && restingHeartRate.isEmpty }
}

protocol HealthDataSource {
    /// False where there is no HealthKit store (for example on a Mac).
    var isAvailable: Bool { get }
    /// Asks for read access. HealthKit does not tell whether it was granted:
    /// a denied type simply returns no samples.
    func requestReadAccess() async throws
    func samples(from: Date, to: Date, calendar: Calendar) async throws -> HealthSamples
    /// Asked for separately, so that a failure here never blocks the other types.
    func stressSignals(from: Date, to: Date, calendar: Calendar) async throws -> StressSignals
}
