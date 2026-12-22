import Foundation

/// A provider that answers what the test tells it to and counts what it was asked.
final class FakeWellbeingAI: WellbeingAI, @unchecked Sendable {
    struct Failed: Error {}

    var availability: AIAvailability = .available
    var canParseEntries = true
    var summaryText: String?
    /// What it can say; each call answers with those whose words are in the clause.
    /// Items without words are returned for every clause.
    var items: [ParsedItem]?
    /// Runs while a parse is pending.
    var whileParsing: (@MainActor () -> Void)?
    private(set) var summaryRequests: [SummaryRequest] = []
    private(set) var parsed: [String] = []

    func summary(_ request: SummaryRequest) async throws -> String {
        summaryRequests.append(request)
        guard let summaryText else { throw Failed() }
        return summaryText
    }

    func parseEntries(_ text: String) async throws -> [ParsedItem] {
        parsed.append(text)
        await whileParsing?()
        guard let items else { throw Failed() }
        return items.filter { $0.text.isEmpty || text.localizedCaseInsensitiveContains($0.text) }
    }
}
