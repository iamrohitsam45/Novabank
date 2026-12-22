import Foundation
import Observation

@MainActor
@Observable
final class CardsModel {
    private(set) var state = Loadable<[VirtualCard]>.loading
    private(set) var accountsWithoutCard: [BankAccount] = []
    var selectedID: String?
    private(set) var isBusy = false
    var message: String?
    private let dependencies: Dependencies
    private let revision: DataRevision

    init(dependencies: Dependencies, revision: DataRevision) {
        self.dependencies = dependencies
        self.revision = revision
    }

    var selected: VirtualCard? { state.value?.first { $0.id == selectedID } ?? state.value?.first }

    func load() async {
        state.finish(await capture { try await dependencies.cards.cards() })
        guard let cards = state.value else { return }
        if selected?.id != selectedID { selectedID = cards.first?.id }
        if let accounts = try? await dependencies.accounts.accounts() {
            let used = Set(cards.map(\.accountID))
            accountsWithoutCard = accounts.filter { $0.status == .active && !used.contains($0.id) }
        }
    }

    func create(for account: BankAccount) async {
        await perform("Your virtual card is ready.") { try await self.dependencies.cards.createCard(accountID: account.id) }
    }
    func toggleFrozen() async {
        guard let card = selected else { return }
        await perform(card.isFrozen ? "Card is active again." : "Card frozen.") { try await self.dependencies.cards.setFrozen(id: card.id, !card.isFrozen) }
    }
    func setControls(online: Bool, international: Bool) async {
        guard let card = selected else { return }
        await perform("Card controls saved.") { try await self.dependencies.cards.setControls(id: card.id, online: online, international: international) }
    }
    func setLimits(perTransaction: Money, monthly: Money) async -> Bool {
        guard let card = selected else { return false }
        return await perform("Card limits saved.") { try await self.dependencies.cards.setLimits(id: card.id, perTransaction: perTransaction, monthly: monthly) }
    }
    func replace() async {
        guard let card = selected else { return }
        await perform("Your new card is ready. The old one no longer works.") { try await self.dependencies.cards.replace(id: card.id) }
    }

    func purchaseFlow(_ purchase: CardPurchase) -> PaymentFlow<Transaction>? {
        guard let card = selected else { return nil }
        let cards = dependencies.cards
        return PaymentFlow(stepUp: dependencies.stepUp) { token, key in
            try await cards.simulatePurchase(id: card.id, purchase, confirmation: token, key: key)
        } onSuccess: { [revision] _ in revision.bump() }
    }

    @discardableResult
    private func perform(_ success: String, _ work: () async throws -> VirtualCard) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let card = try await work()
            selectedID = card.id
            revision.bump()
            await load()
            message = success
            return true
        } catch {
            if !error.isCancellation { message = error.userMessage }
            return false
        }
    }
}
