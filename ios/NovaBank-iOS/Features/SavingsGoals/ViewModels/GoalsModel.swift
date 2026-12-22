import Foundation
import Observation

@MainActor
@Observable
final class GoalsModel {
    private(set) var state = Loadable<[SavingsGoal]>.loading
    private(set) var accounts: [BankAccount] = []
    var error: String?
    private(set) var isBusy = false
    private let dependencies: Dependencies
    private let revision: DataRevision

    init(dependencies: Dependencies, revision: DataRevision) {
        self.dependencies = dependencies
        self.revision = revision
    }

    func goal(id: String) -> SavingsGoal? { state.value?.first { $0.id == id } }

    func load() async {
        state.finish(await capture { try await dependencies.planning.goals() })
        if let loaded = try? await dependencies.accounts.accounts() { accounts = loaded.filter { $0.status == .active } }
    }

    func create(name: String, kind: SavingsGoal.Kind, target: Money, date: Date) async -> Bool {
        await change { _ = try await self.dependencies.planning.createGoal(name: name, kind: kind, target: target, date: date) }
    }
    func delete(id: String) async -> Bool { await change { try await self.dependencies.planning.deleteGoal(id: id) } }

    func moveFlow(_ move: GoalMove) -> PaymentFlow<SavingsGoal> {
        let planning = dependencies.planning
        return PaymentFlow(stepUp: dependencies.stepUp) { token, key in
            try await planning.moveGoalMoney(move, confirmation: token, key: key)
        } onSuccess: { [weak self] updated in
            guard let self else { return }
            state = .loaded((state.value ?? []).map { $0.id == updated.id ? updated : $0 })
            revision.bump()
        }
    }

    private func change(_ work: () async throws -> Void) async -> Bool {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await work()
            await load()
            return true
        } catch {
            self.error = error.userMessage
            return false
        }
    }
}
