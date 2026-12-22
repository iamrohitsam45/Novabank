import Foundation
import Observation

@MainActor
@Observable
final class InsightsModel {
    private(set) var report = Loadable<InsightReport>.loading
    var query = ""
    private(set) var results: Loadable<[Transaction]>?
    private let planning: any PlanningRepository
    private let transactions: any TransactionRepository

    init(planning: any PlanningRepository, transactions: any TransactionRepository) {
        self.planning = planning
        self.transactions = transactions
    }

    func load() async { report.finish(await capture { try await planning.insights() }) }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return clearSearch() }
        results = .loading
        let result = await capture { try await transactions.search(query: text) }
        results?.finish(result)
    }

    func clearSearch() {
        query = ""
        results = nil
    }
}
