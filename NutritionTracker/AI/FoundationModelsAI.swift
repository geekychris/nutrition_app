#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// Apple's on-device model. Neither the typed text nor the output is logged.
@available(iOS 26.0, *)
struct FoundationModelsAI: WellbeingAI {
    private static let summaryInstructions = """
        You reword findings from a person's own diary into a short summary in English, \
        in 2 to 4 sentences, speaking to them as "you".
        Use only the findings you are given. Do not add, rank or calculate anything.
        Write every number as digits, exactly as given.
        Describe only what tends to go together. Give no advice and no explanations.
        """

    private static let parsingInstructions = """
        Extract the sleep, activity, sunlight and drinks that are written in the sentence.
        Extract only what is written: leave a field empty when the sentence does not say it.
        Report clock hours exactly as written, and am or pm only if written.
        Anything else, such as food, is of kind "other".
        """

    var availability: AIAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale() ? .available : .unavailable(.unsupportedLanguage)
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .unavailable(.deviceNotEligible)
            case .appleIntelligenceNotEnabled: return .unavailable(.notEnabled)
            case .modelNotReady: return .unavailable(.modelNotReady)
            @unknown default: return .unavailable(.other)
            }
        }
    }

    var canParseEntries: Bool { true }

    func summary(_ request: SummaryRequest) async throws -> String {
        // A session per request: no history.
        let session = LanguageModelSession(instructions: Self.summaryInstructions)
        return try await session.respond(to: "Findings:\n\(request.facts)").content
    }

    func parseEntries(_ text: String) async throws -> [ParsedItem] {
        let session = LanguageModelSession(instructions: Self.parsingInstructions)
        let response = try await session.respond(
            to: text, generating: GeneratedEntries.self,
            options: GenerationOptions(temperature: 0))
        return response.content.items.map(\.parsed)
    }
}

@available(iOS 26.0, *)
@Generable
private struct GeneratedEntries {
    @Guide(description: "One item for each thing in the sentence", .maximumCount(8))
    var items: [GeneratedEntry]
}

@available(iOS 26.0, *)
@Generable
private struct GeneratedEntry {
    @Guide(.anyOf(["sleep", "activity", "sunlight", "drink", "other"]))
    var kind: String
    @Guide(description: "The words of the sentence this comes from")
    var words: String
    @Guide(description: "For an activity: walk, run, cycle, strength, swim, yoga or other")
    var activity: String?
    @Guide(description: "For a drink: its name, such as coke or coffee")
    var drinkName: String?
    @Guide(description: "How long it lasted, in minutes")
    var minutes: Int?
    @Guide(description: "How many drinks")
    var quantity: Int?
    @Guide(description: "Volume of one drink in millilitres, only if written")
    var volumeMl: Int?
    @Guide(description: "For sleep, how good: 1 very bad, 2 bad, 3 ok, 4 good, 5 great")
    var quality: Int?
    @Guide(description: "The clock hour it happened, as written")
    var hour: Int?
    var minute: Int?
    @Guide(description: "am or pm for hour, only if written")
    var meridiem: String?
    @Guide(description: "The clock hour the person went to bed, as written")
    var bedHour: Int?
    var bedMinute: Int?
    @Guide(description: "am or pm for bedHour, only if written")
    var bedMeridiem: String?
    @Guide(description: "The clock hour the person woke up, as written")
    var wakeHour: Int?
    var wakeMinute: Int?
    @Guide(description: "am or pm for wakeHour, only if written")
    var wakeMeridiem: String?

    var parsed: ParsedItem {
        func half(_ text: String?) -> Meridiem? {
            text.flatMap { Meridiem(rawValue: $0.lowercased().filter(\.isLetter)) }
        }
        return ParsedItem(
            kind: ParsedKind(rawValue: kind) ?? .other, text: words, activity: activity,
            drinkName: drinkName, minutes: minutes, quantity: quantity, volumeMl: volumeMl,
            quality: quality, hour: hour, minute: minute, meridiem: half(meridiem),
            bedHour: bedHour, bedMinute: bedMinute, bedMeridiem: half(bedMeridiem),
            wakeHour: wakeHour, wakeMinute: wakeMinute, wakeMeridiem: half(wakeMeridiem))
    }
}
#endif
