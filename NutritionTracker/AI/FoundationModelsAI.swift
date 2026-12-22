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
        Write one sentence naming the period, then one sentence for each finding with its \
        own figures. Never put two findings in one sentence, and say each finding only once.
        Write every number as digits, exactly as given.
        Describe only what tends to go together. Give no advice and no explanations.
        """

    private static let parsingInstructions = """
        You are given a few words from a person's diary. Say what they are about: \
        sleep (including going to bed or waking up), activity (exercise), sunlight, \
        drink, or other (anything else, such as food or work).
        Usually there is exactly one thing.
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
    @Guide(description: "Usually one item", .maximumCount(3))
    var items: [GeneratedEntry]
}

/// No figures are asked for: `TypedWords` reads them.
@available(iOS 26.0, *)
@Generable
private struct GeneratedEntry {
    @Guide(.anyOf(["sleep", "activity", "sunlight", "drink", "other"]))
    var kind: String
    @Guide(description: "The words this comes from")
    var words: String
    @Guide(description: "For an activity: walk, run, cycle, strength, swim, yoga or other")
    var activity: String?
    @Guide(description: "For a drink: its name, such as coke or coffee")
    var drinkName: String?

    var parsed: ParsedItem {
        ParsedItem(kind: ParsedKind(rawValue: kind) ?? .other, text: words,
                   activity: activity, drinkName: drinkName)
    }
}
#endif
