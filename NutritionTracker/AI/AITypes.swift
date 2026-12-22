import Foundation

// Plain values exchanged with a `WellbeingAI`. Nothing here knows which model, if any,
// is behind it, nor anything about SwiftData.

/// What a provider may word: the findings as text, and what is shown without a model.
struct SummaryRequest: Equatable, Sendable {
    var facts: String
    var template: String
}

enum ParsedKind: String, CaseIterable, Sendable {
    case sleep, activity, sunlight, drink, other
}

enum Meridiem: String, CaseIterable, Sendable {
    case am, pm
}

/// One thing found in a typed sentence, as it was written: nothing is resolved or
/// defaulted here (see `QuickEntryMapper`). A provider only needs to give the kind and
/// names; `TypedWords` reads every value from the typed words and replaces the rest.
struct ParsedItem: Equatable, Sendable {
    var kind: ParsedKind
    /// The words it came from.
    var text: String = ""
    var activity: String?
    var drinkName: String?
    /// How long it lasted.
    var minutes: Int?
    var quantity: Int?
    var volumeMl: Int?
    /// Sleep quality, 1-5.
    var quality: Int?
    /// When it happened.
    var hour: Int?
    var minute: Int?
    var meridiem: Meridiem?
    var bedHour: Int?
    var bedMinute: Int?
    var bedMeridiem: Meridiem?
    var wakeHour: Int?
    var wakeMinute: Int?
    var wakeMeridiem: Meridiem?
    /// The rough hour of "this morning" and the like, used when no time was typed.
    var dayPartHour: Int?
}

enum AIUnavailableReason: CaseIterable, Sendable {
    case deviceNotEligible, notEnabled, modelNotReady, osTooOld, unsupportedLanguage, other

    var message: String {
        switch self {
        case .deviceNotEligible: return "This device does not support Apple Intelligence."
        case .notEnabled: return "Apple Intelligence is turned off."
        case .modelNotReady: return "The Apple Intelligence model is not ready yet."
        case .osTooOld: return "Apple Intelligence needs iOS 26 or later."
        case .unsupportedLanguage: return "Apple Intelligence does not support this language."
        case .other: return "Apple Intelligence is not available."
        }
    }
}

enum AIAvailability: Equatable, Sendable {
    case available
    case unavailable(AIUnavailableReason)
}
