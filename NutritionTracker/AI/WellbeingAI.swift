import Foundation

/// Something that can word findings and read a typed sentence. It never finds, ranks
/// or calculates anything, and it never saves.
protocol WellbeingAI: Sendable {
    var availability: AIAvailability { get }
    var canParseEntries: Bool { get }
    func summary(_ request: SummaryRequest) async throws -> String
    func parseEntries(_ text: String) async throws -> [ParsedItem]
}

/// What the screens talk to. The Settings switch, the fallback to the template and the
/// checks on the output are applied here, so that they hold for every provider.
struct WellbeingAssistant {
    static let maximumInputLength = 500
    static let maximumItems = 8

    let provider: any WellbeingAI
    var isEnabled: () -> Bool = { SettingsManager.shared.aiFeaturesEnabled }

    /// The on-device model where the system has one.
    static var system: WellbeingAssistant {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return WellbeingAssistant(provider: FoundationModelsAI())
        }
        return WellbeingAssistant(provider: TemplateAI(availability: .unavailable(.osTooOld)))
        #else
        return WellbeingAssistant(provider: TemplateAI(availability: .unavailable(.other)))
        #endif
    }

    private var usesModel: Bool {
        isEnabled() && provider.availability == .available
    }

    var canQuickEnter: Bool {
        usesModel && provider.canParseEntries
    }

    /// The provider's wording if it passes `SummaryCheck`, otherwise the template.
    func summary(for report: InsightReport, text: InsightText = InsightText()) async -> String {
        let request = TemplateAI.request(for: report, text: text)
        // Without findings there is nothing for a model to word.
        guard !report.findings.isEmpty, usesModel else { return request.template }
        do {
            let worded = try await provider.summary(request)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return SummaryCheck.accepts(worded, facts: request.facts) ? worded : request.template
        } catch {
            return request.template
        }
    }

    /// The provider is asked about one clause at a time, and says what kind of thing it
    /// is; the values come from the typed words (`TypedWords`).
    func parse(_ text: String) async throws -> [ParsedItem] {
        let input = String(text.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(Self.maximumInputLength))
        guard !input.isEmpty, canQuickEnter else { return [] }
        var items: [ParsedItem] = []
        var failure: Error?
        var answered = false
        for clause in TypedWords.clauses(input) where items.count < Self.maximumItems {
            var found: [ParsedItem] = []
            do {
                found = try await provider.parseEntries(clause)
                answered = true
            } catch {
                // One refused clause is listed as not added; it does not lose the rest.
                failure = error
            }
            items += TypedWords.items(from: found, clause: clause)
        }
        if let failure, !answered { throw failure }
        return Array(items.prefix(Self.maximumItems))
    }
}
