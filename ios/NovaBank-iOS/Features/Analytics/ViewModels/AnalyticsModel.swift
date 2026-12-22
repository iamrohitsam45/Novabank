import Foundation
import Observation

@MainActor
@Observable
final class AnalyticsModel {
    let months = MonthLabel.recent(6)
    var month: String
    var trendLength = 6
    private(set) var overview = Loadable<SpendingOverview>.loading
    private(set) var trend = Loadable<[MonthlyFlow]>.loading
    var error: String?
    private let planning: any PlanningRepository

    init(planning: any PlanningRepository) {
        self.planning = planning
        month = months.first ?? ""
    }

    func loadOverview() async {
        let requested = month
        let result = await capture { try await planning.overview(month: requested) }
        guard requested == month else { return }
        if overview.value?.month != requested { overview = .loading }
        overview.finish(result)
    }

    func loadTrend() async {
        let requested = trendLength
        let result = await capture { try await planning.trend(months: requested) }
        guard requested == trendLength else { return }
        trend.finish(result)
    }

    func setBudget(_ category: TransactionCategory, limit: Money) async -> Bool {
        await change { try await self.planning.setBudget(category: category, limit: limit) }
    }
    func removeBudget(_ category: TransactionCategory) async -> Bool {
        await change { try await self.planning.removeBudget(category: category) }
    }

    private func change(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            await loadOverview()
            return true
        } catch {
            self.error = error.userMessage
            return false
        }
    }
}
