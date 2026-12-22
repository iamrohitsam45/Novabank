import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(NovaBankCore)
@testable import NovaBankCore
#else
@testable import NovaBank
#endif

private let liveURL = ProcessInfo.processInfo.environment["NOVABANK_API"].flatMap { $0.isEmpty ? nil : URL(string: $0) }

/// The app's real networking and repositories against a real, seeded backend. Skipped unless
/// NOVABANK_API is set: `NOVABANK_API=http://localhost:4000 swift test --filter LiveServer`.
@MainActor @Suite(.enabled(if: liveURL != nil), .serialized) struct LiveServerTests {
    private func signIn(_ email: String) async throws -> TestWorld {
        let world = makeWorld(transport: URLSessionTransport(), baseURL: try #require(liveURL))
        if case .needsOTP(let challenge) = try await world.dependencies.auth.signIn(email: email, password: "DemoPass2026") {
            _ = try await world.dependencies.auth.verifyOTP(challengeID: challenge.id, code: try #require(challenge.demoCode))
        }
        return world
    }

    @Test func everyReadDecodes() async throws {
        let d = try await signIn("aarav@demo.novabank.app").dependencies
        let dashboard = try await d.accounts.dashboard().value
        #expect(dashboard.accounts.count >= 2)
        #expect(dashboard.totalAvailable == dashboard.savings + dashboard.current)
        let account = try #require(dashboard.accounts.first)
        #expect(AccountNumber.isValid(account.accountNumber))
        let month = MonthLabel.recent(1)[0]
        #expect(FileManager.default.fileExists(atPath: try await d.accounts.statementPDF(id: account.id, month: month).path))
        let page = try await d.transactions.transactions(filter: TransactionFilter(), cursor: nil)
        #expect(page.items.count == 25)
        let next = try await d.transactions.transactions(filter: TransactionFilter(), cursor: page.nextCursor)
        #expect(Set(page.items.map(\.id)).isDisjoint(with: next.items.map(\.id)))
        _ = try await d.transactions.receiptPDF(id: page.items[0].id)
        #expect(try await d.transactions.search(query: "food over 1000 last month").allSatisfy { $0.category == .food && $0.amount.minor >= 1000_00 })
        #expect(try await d.cards.cards().first?.maskedNumber.hasPrefix("DEMO") == true)
        #expect(try await d.planning.overview(month: month).month == month)
        #expect(try await d.planning.trend(months: 6).count == 6)
        #expect(try await !d.planning.goals().isEmpty)
        #expect(try await !d.planning.insights().insights.isEmpty)
        #expect(try await !d.bills.savedBillers().isEmpty)
        #expect(try await !d.bills.history().isEmpty)
        #expect(try await !d.bills.billers(category: .gas).isEmpty)
        #expect(try await !d.notifications.feed(cursor: nil).page.items.isEmpty)
        #expect(try await d.profile.profile().hasPIN)
        #expect(try await d.profile.sessions().contains { $0.isCurrent })
        _ = try await d.transfers.moneyRequests()
    }

    @Test func paymentsWorkAndReplaysDoNotPayTwice() async throws {
        let d = try await signIn("diya@demo.novabank.app").dependencies
        let source = try #require(try await d.accounts.accounts().first)
        let payee = try #require(try await d.transfers.beneficiaries().first)
        let draft = TransferDraft(sourceAccountID: source.id, destination: .beneficiary(id: payee.id), amount: Money(minor: 101_01), remarks: "Live test")
        let key = IdempotencyKey()
        let first = try await d.transfers.transfer(draft, confirmation: d.stepUp.confirm(pin: "246810"), key: key)
        let replay = try await d.transfers.transfer(draft, confirmation: d.stepUp.confirm(pin: "246810"), key: key)
        #expect(first == replay)
        #expect(try await d.accounts.account(id: source.id).available == source.available - draft.amount)

        let goal = try #require(try await d.planning.goals().first)
        let moved = try await d.planning.moveGoalMoney(GoalMove(goalID: goal.id, accountID: source.id, amount: Money(minor: 500_00), direction: .contribute), confirmation: d.stepUp.confirm(pin: "246810"), key: IdempotencyKey())
        #expect(moved.saved == goal.saved + Money(minor: 500_00))
        let biller = try #require(try await d.bills.savedBillers().first)
        let bill = try await d.bills.pay(BillDraft(billerID: biller.biller.id, savedBillerID: biller.id, consumerNumber: biller.consumerNumber, accountID: source.id, amount: Money(minor: 99_00)), confirmation: d.stepUp.confirm(pin: "246810"), key: IdempotencyKey())
        #expect(bill.status == .completed)
        let card = try #require(try await d.cards.cards().first)
        #expect(try await d.cards.setFrozen(id: card.id, true).isFrozen)
        await #expect(throws: AppError.server(status: 422, code: "CARD_NOT_ACTIVE", message: "This card is frozen or replaced.")) {
            try await d.cards.simulatePurchase(id: card.id, CardPurchase(merchant: "Cafe", amount: Money(minor: 100), category: .food, isOnline: true, isInternational: false), confirmation: d.stepUp.confirm(pin: "246810"), key: IdempotencyKey())
        }
        #expect(try await !d.cards.setFrozen(id: card.id, false).isFrozen)
        #expect(try await d.profile.update(ProfileChanges(city: .some(nil), theme: .dark)).city == nil)
    }

    @Test func signOutEndsTheServerSession() async throws {
        let world = try await signIn("kabir@demo.novabank.app")
        let tokens = try #require(await world.session.current())
        await world.dependencies.auth.signOut()
        try await world.session.save(tokens)
        await #expect(throws: AppError.sessionExpired) { try await world.dependencies.accounts.accounts() }
    }

    #if canImport(Darwin) // Foundation on Linux cannot open WebSockets.
    @Test(.timeLimit(.minutes(1))) func realTimeEventsArrive() async throws {
        let world = try await signIn("kabir@demo.novabank.app")
        let client = RealtimeClient(baseURL: try #require(liveURL), session: world.session)
        let listener = Task { () -> RealtimeEvent? in
            for await event in client.events() { return event }
            return nil
        }
        try await Task.sleep(for: .seconds(1)) // Time to connect.
        let card = try #require(try await world.dependencies.cards.cards().first)
        _ = try await world.dependencies.cards.setFrozen(id: card.id, !card.isFrozen)
        #expect(await listener.value == .notificationCreated)
        _ = try await world.dependencies.cards.setFrozen(id: card.id, card.isFrozen)
    }
    #endif
}
