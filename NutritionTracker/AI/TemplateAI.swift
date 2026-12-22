import Foundation

/// The words used without a model. It cannot read sentences: Quick add does that job.
struct TemplateAI: WellbeingAI {
    struct CannotParse: Error {}

    private static let findingCount = 3

    var availability: AIAvailability = .unavailable(.other)
    var canParseEntries: Bool { false }

    func summary(_ request: SummaryRequest) async throws -> String {
        request.template
    }

    func parseEntries(_ text: String) async throws -> [ParsedItem] {
        throw CannotParse()
    }

    static func request(for report: InsightReport, text: InsightText = InsightText()) -> SummaryRequest {
        let period = "Looking at the last \(report.periodDays) days of your own data."
        let findings = report.findings.prefix(findingCount)

        guard !findings.isEmpty else {
            var status = text.status(report) ?? period
            if !status.hasSuffix(".") { status += "." }
            let template = "\(status) Meals logged on \(report.coverage.meals) of \(report.periodDays) days."
            return SummaryRequest(facts: template, template: template)
        }

        let template = ([period] + findings.map { text.title($0) + "." }).joined(separator: " ")
        let facts = ([period] + findings.map { "\(text.title($0)). \(text.detail($0))" })
            .joined(separator: "\n")
        return SummaryRequest(facts: facts, template: template)
    }
}
