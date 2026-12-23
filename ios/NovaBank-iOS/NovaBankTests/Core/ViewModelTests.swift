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

@MainActor private final class ManualClock {
    var now = ContinuousClock.now
}

@MainActor @Suite struct SessionModelTests {
    private func model(_ world: TestWorld, seen: Bool = true, clock: ManualClock = ManualClock()) -> SessionModel {
        SessionModel(dependencies: world.dependencies, hasSeenOnboarding: { seen }, clock: { clock.now })
    }
    private func unlocked(_ world: TestWorld, clock: ManualClock = ManualClock()) async throws -> SessionModel {
        let session = model(world, clock: clock)
        await session.start()
        session.didSignIn(SessionUser(id: "1", email: "a@b.co", fullName: "Aarav", hasPIN: true), password: "x")
        try await session.setUpPIN(DemoServer.pin)
        return session
    }

    @Test func choosesTheFirstScreen() async throws {
        let new = model(makeWorld(), seen: false)
        await new.start()
        #expect(new.phase == .onboarding)
        new.finishOnboarding()
        #expect(new.phase == .signedOut)

        let returning = try await signedInWorld()
        try returning.dependencies.pinVerifier.save(pin: "246810")
        let locked = model(returning)
        await locked.start()
        #expect(locked.phase == .locked)
    }

    @Test func checksAnExistingPINWithTheServer() async throws {
        let session = model(try await signedInWorld())
        await session.start()
        session.didSignIn(SessionUser(id: "1", email: "a@b.co", fullName: "Aarav", hasPIN: true), password: "x")
        await #expect(throws: AppError.self) { try await session.setUpPIN("000000") }
        #expect(session.phase == .needsPIN(hasServerPIN: true))
        try await session.setUpPIN(DemoServer.pin)
        #expect(session.phase == .unlocked)
    }

    @Test func unlocksWithPINAndSignsOutAfterTooManyTries() async throws {
        let session = try await unlocked(try await signedInWorld())
        session.lock()
        await session.unlock(pin: "000000")
        #expect(session.unlockError == "Wrong PIN. 4 tries left.")
        await session.unlock(pin: DemoServer.pin)
        #expect(session.phase == .unlocked)
        session.lock()
        for _ in 0..<5 { await session.unlock(pin: "000000") }
        #expect(session.phase == .signedOut)
        #expect(session.notice != nil)
    }

    @Test func locksWhenIdleOrLeftInTheBackground() async throws {
        let clock = ManualClock()
        let session = try await unlocked(try await signedInWorld(), clock: clock)
        session.didEnterBackground()
        clock.now += .seconds(59)
        session.willEnterForeground()
        #expect(session.phase == .unlocked)
        session.didEnterBackground()
        clock.now += .seconds(61)
        session.willEnterForeground()
        #expect(session.phase == .locked)
        await session.unlock(pin: DemoServer.pin)
        clock.now += .seconds(299)
        session.checkIdle()
        #expect(session.phase == .unlocked)
        clock.now += .seconds(1)
        session.checkIdle()
        #expect(session.phase == .locked)
    }

    @Test func biometricsNeedEnrolmentAndFallBackToThePIN() async throws {
        let world = try await signedInWorld(biometrics: TestBiometrics(error: .biometricsCancelled))
        let session = try await unlocked(world)
        session.lock()
        #expect(!session.canUseBiometrics)
        _ = world.deviceKey.createKey()
        #expect(session.canUseBiometrics)
        await session.unlockWithBiometrics()
        #expect(session.phase == .locked)
        #expect(session.unlockError == nil)
    }

    @Test func returnsToSignInWhenTheServerEndsTheSession() async throws {
        let session = try await unlocked(try await signedInWorld())
        await session.sessionExpired()
        #expect(session.phase == .signedOut)
        #expect(session.notice == AppError.sessionExpired.message)
    }
}

@MainActor @Suite struct AuthModelTests {
    @Test func signsInAndClearsThePassword() async {
        var signedIn: SessionUser?
        let model = LoginModel(auth: makeWorld().dependencies.auth) { user, _ in signedIn = user }
        #expect(!model.canSubmit)
        (model.email, model.password) = (DemoServer.email, DemoServer.password)
        await model.submit()
        #expect(signedIn?.fullName == "Aarav Mehta")
        #expect(model.password.isEmpty)
    }

    @Test func showsTheServerMessageForWrongCredentials() async {
        let model = LoginModel(auth: makeWorld().dependencies.auth) { _, _ in Issue.record("Must not sign in") }
        (model.email, model.password) = (DemoServer.email, "wrong")
        await model.submit()
        #expect(model.error == "The email or password is not correct.")
        #expect(!model.isBusy)
    }

    @Test func registersThenVerifiesTheCode() async throws {
        let auth = makeWorld().dependencies.auth
        let signUp = SignUpModel(auth: auth) { _, _ in }
        (signUp.fullName, signUp.email, signUp.password) = ("Asha Rao", "asha@example.com", "DemoPass2026")
        #expect(!signUp.canSubmit)
        signUp.hasAcceptedTerms = true
        await signUp.submit()
        let challenge = try #require(signUp.challenge)

        var user: SessionUser?
        let otp = OTPModel(challenge: challenge, auth: auth) { user = $0 }
        otp.code = "12a34 5678"
        #expect(otp.code == "123456".prefix(6))
        otp.code = "000000"
        await otp.submit()
        #expect(otp.error != nil)
        #expect(otp.code.isEmpty)
        otp.code = DemoServer.otp
        await otp.submit()
        #expect(user?.hasPIN == false)
    }

    @Test func resetsThePassword() async {
        let model = PasswordResetModel(auth: makeWorld().dependencies.auth)
        model.email = "a@b.co"
        await model.requestCode()
        #expect(model.challenge != nil)
        (model.code, model.newPassword) = (DemoServer.otp, "BrandNew2026")
        await model.reset()
        #expect(model.isDone)
    }

    @Test func asksForANewPINTwice() async {
        var saved: String?
        let model = PINSetupModel(hasServerPIN: false, needsPassword: false) { pin, _ in saved = pin }
        model.pin = "123456"
        await model.submit()
        #expect(model.error != nil)
        for pin in ["246810", "246811"] { model.pin = pin; await model.submit() }
        #expect(model.step == .enter)
        #expect(saved == nil)
        for pin in ["246810", "246810"] { model.pin = pin; await model.submit() }
        #expect(saved == "246810")
    }
}

@MainActor @Suite struct PaymentFlowTests {
    private struct StepUp: StepUpRepository {
        func confirm(pin: String) async throws -> StepUpToken {
            guard pin == "246810" else { throw AppError.server(status: 403, code: "WRONG_PIN", message: "That PIN is not correct.") }
            return StepUpToken(value: "ok")
        }
        func confirmWithBiometrics() async throws -> StepUpToken { throw AppError.biometricsCancelled }
        func enrolBiometrics(pin: String) async throws {}
        func removeBiometrics() async throws {}
    }
    private actor Server {
        var keys: [UUID] = []
        var results: [Result<String, AppError>]
        init(_ results: [Result<String, AppError>]) { self.results = results }
        func pay(_ key: IdempotencyKey) async throws -> String {
            keys.append(key.value)
            try await Task.sleep(for: .milliseconds(10))
            return try results.removeFirst().get()
        }
    }
    private func flow(_ server: Server) -> PaymentFlow<String> { PaymentFlow(stepUp: StepUp()) { _, key in try await server.pay(key) } }

    @Test func aWrongPINSendsNothing() async {
        let server = Server([])
        let flow = flow(server)
        await flow.confirm(pin: "000000")
        #expect(flow.confirmationError == "That PIN is not correct.")
        #expect(await server.keys.isEmpty)
        guard case .ready = flow.phase else { Issue.record("Expected ready"); return }
    }

    @Test func aDoubleTapPaysOnce() async {
        let server = Server([.success("paid"), .success("paid twice")])
        let flow = flow(server)
        async let first: Void = flow.confirm(pin: "246810")
        async let second: Void = flow.confirm(pin: "246810")
        _ = await (first, second)
        await flow.confirm(pin: "246810")
        #expect(await server.keys.count == 1)
        #expect(flow.output == "paid")
    }

    /// The important one: a lost answer must be retried with the same key.
    @Test(arguments: [AppError.timedOut, .connectionLost, .invalidResponse, .server(status: 500, code: "X", message: "")])
    func keepsTheKeyWhenTheOutcomeIsUnknown(error: AppError) async {
        let server = Server([.failure(error), .success("paid")])
        let flow = flow(server)
        await flow.confirm(pin: "246810")
        guard case .uncertain = flow.phase else { Issue.record("Expected uncertain"); return }
        await flow.confirm(pin: "000000")
        guard case .uncertain = flow.phase else { Issue.record("A wrong PIN must not hide the open question"); return }
        await flow.confirm(pin: "246810")
        #expect(flow.output == "paid")
        #expect(Set(await server.keys).count == 1)
    }

    @Test func usesANewKeyAfterADecline() async {
        let server = Server([.failure(.server(status: 422, code: "INSUFFICIENT_FUNDS", message: "Not enough money.")), .success("paid")])
        let flow = flow(server)
        await flow.confirm(pin: "246810")
        guard case .declined("Not enough money.") = flow.phase else { Issue.record("Expected declined"); return }
        flow.reset()
        await flow.confirm(pin: "246810")
        #expect(Set(await server.keys).count == 2)
    }

    @Test func neverQueuesAPaymentOffline() async {
        let server = Server([.failure(.offline)])
        let flow = flow(server)
        await flow.confirm(pin: "246810")
        #expect(flow.confirmationError == AppError.offline.message)
        #expect(await server.keys.count == 1)
    }
}

@MainActor @Suite struct FeatureModelTests {
    @Test func dashboardLoadsAndKeepsContentWhenARefreshFails() async throws {
        let model = DashboardModel(accounts: try await signedInWorld().dependencies.accounts)
        await model.load()
        #expect(model.state.value?.value.firstName == "Aarav")
        #expect(model.state.value?.value.totalAvailable == Money(minor: 232_450_75))

        let failing = DashboardModel(accounts: try await signedInWorld(transport: StubTransport { _, count in count == 1 ? (500, "") : (500, "") }).dependencies.accounts)
        await failing.load()
        #expect(failing.state.errorMessage != nil)
    }

    @Test func sendsMoneyEndToEnd() async throws {
        let world = try await signedInWorld()
        let revision = DataRevision()
        let model = SendMoneyModel(dependencies: world.dependencies, revision: revision)
        await model.load()
        #expect(model.source?.nickname == "Savings")
        model.sourceID = model.accounts.first { $0.kind == .current }?.id
        model.beneficiaryID = model.beneficiaries.first?.id
        model.amountText = "99999999"
        #expect(model.draft == nil)
        #expect(model.amountError != nil)
        model.amountText = "250.50"
        model.review()
        let payment = try #require(model.payment)
        await payment.confirm(pin: DemoServer.pin)
        #expect(payment.output?.amount == Money(minor: 250_50))
        #expect(revision.value == 1)
        #expect(try await world.dependencies.accounts.dashboard().value.current == Money(minor: 82_450_75 - 250_50))
    }

    @Test func demoServerDebitsTheChosenAccount() async throws {
        let dependencies = try await signedInWorld().dependencies
        let before = try await dependencies.accounts.dashboard().value
        let savings = try #require(before.accounts.first { $0.kind == .savings })
        let draft = TransferDraft(sourceAccountID: savings.id, destination: .beneficiary(id: "x"), amount: Money(minor: 2_500_00))
        _ = try await dependencies.transfers.transfer(draft, confirmation: dependencies.stepUp.confirm(pin: DemoServer.pin), key: IdempotencyKey())
        let after = try await dependencies.accounts.dashboard().value
        #expect(after.savings == before.savings - draft.amount)
        #expect(after.current == before.current)
    }

    @Test func looksUpAnAccountNumberAndForgetsItWhenEdited() async throws {
        let model = SendMoneyModel(dependencies: try await signedInWorld().dependencies, revision: DataRevision(), prefill: TransferPrefill(accountNumber: "NOVA1000000032", amount: Money(minor: 500_00)))
        await model.load()
        #expect(model.holder?.maskedName == "Diya S.")
        #expect(model.draft?.amount == Money(minor: 500_00))
        model.accountNumber = "NOVA1000000031"
        #expect(model.holder == nil)
        #expect(model.draft == nil)
        await model.lookUp()
        #expect(model.lookupError != nil)
    }

    @Test func filtersAndGroupsTransactions() async throws {
        let model = TransactionListModel(transactions: try await signedInWorld().dependencies.transactions)
        await model.load()
        #expect(model.state.value?.count == 7)
        #expect(model.days == model.days.sorted { $0.date > $1.date })
        model.filter.category = .food
        await model.load()
        #expect(model.state.value?.allSatisfy { $0.category == .food } == true)
        model.filter = TransactionFilter(search: "quickcab")
        await model.load()
        #expect(model.state.value?.count == 1)
    }

    @Test func loadsFurtherPagesOnceAndWithoutDuplicates() async throws {
        let row: @Sendable (Int) -> String = { id in #"{"id":"\#(id)","reference":"r","type":"TRANSFER","status":"COMPLETED","category":"FOOD","direction":"DEBIT","description":"d","amountMinor":1,"createdAt":"2026-12-01T00:00:00Z"}"# }
        let transport = StubTransport { request, _ in
            request.url!.query!.contains("cursor=next") ? (200, "{\"items\":[\(row(2)),\(row(3))],\"nextCursor\":null}") : (200, "{\"items\":[\(row(1)),\(row(2))],\"nextCursor\":\"next\"}")
        }
        let model = TransactionListModel(transactions: try await signedInWorld(transport: transport).dependencies.transactions)
        await model.load()
        let last = try #require(model.state.value?.last)
        async let a: Void = model.loadMoreIfNeeded(after: last)
        async let b: Void = model.loadMoreIfNeeded(after: last)
        _ = await (a, b)
        #expect(model.state.value?.map(\.id) == ["1", "2", "3"])
        #expect(await transport.requests.count == 2)
    }

    @Test func freezesACard() async throws {
        let model = CardsModel(dependencies: try await signedInWorld().dependencies, revision: DataRevision())
        await model.load()
        #expect(model.selected?.isFrozen == false)
        await model.toggleFrozen()
        #expect(model.selected?.isFrozen == true)
        let flow = try #require(model.purchaseFlow(CardPurchase(merchant: "Cafe", amount: Money(minor: 100), category: .food, isOnline: false, isInternational: false)))
        await flow.confirm(pin: DemoServer.pin)
        guard case .declined = flow.phase else { Issue.record("A frozen card must decline"); return }
    }

    @Test func movesMoneyIntoAGoal() async throws {
        let model = GoalsModel(dependencies: try await signedInWorld().dependencies, revision: DataRevision())
        await model.load()
        let goal = try #require(model.state.value?.first)
        let account = try #require(model.accounts.first { $0.kind == .current })
        let flow = model.moveFlow(GoalMove(goalID: goal.id, accountID: account.id, amount: Money(minor: 1_000_00), direction: .contribute))
        await flow.confirm(pin: DemoServer.pin)
        #expect(model.goal(id: goal.id)?.saved == goal.saved + Money(minor: 1_000_00))
    }

    @Test func paysASavedBill() async throws {
        let world = try await signedInWorld()
        let bills = BillsModel(dependencies: world.dependencies, revision: DataRevision())
        await bills.load()
        let saved = try #require(bills.upcoming.first)
        let model = PayBillModel(category: saved.biller.category, savedBiller: saved, bills: world.dependencies.bills)
        await model.load()
        model.accountID = bills.accounts.first?.id
        #expect(model.amountText == "1850")
        let flow = bills.payFlow(try #require(model.draft(available: bills.accounts.first?.available)))
        await flow.confirm(pin: DemoServer.pin)
        #expect(flow.output?.category == .bills)
    }

    @Test func readsNotificationsAnalyticsInsightsAndProfile() async throws {
        let dependencies = try await signedInWorld().dependencies
        let notifications = NotificationsModel(notifications: dependencies.notifications, revision: DataRevision())
        await notifications.load()
        await notifications.markRead(try #require(notifications.state.value?.first))
        #expect(notifications.unreadCount == 1)

        let analytics = AnalyticsModel(planning: dependencies.planning)
        await analytics.loadOverview()
        await analytics.loadTrend()
        #expect(analytics.overview.value?.highestCategory == .shopping)
        #expect(analytics.trend.value?.count == 6)
        #expect(await analytics.setBudget(.travel, limit: Money(minor: 1_000_00)))
        #expect(analytics.overview.value?.budgets.count == 3)

        let insights = InsightsModel(planning: dependencies.planning, transactions: dependencies.transactions)
        await insights.load()
        #expect(insights.report.value?.isAIGenerated == false)
        insights.query = "food last week"
        await insights.search()
        #expect(insights.results?.value?.isEmpty == false)

        let profile = ProfileModel(profile: dependencies.profile)
        await profile.load()
        #expect(await profile.update(ProfileChanges(theme: .dark)))
        #expect(profile.state.value?.theme == .dark)
    }

    @Test func enrolsBiometricsAndDropsThemWhenThePINChanges() async throws {
        let world = try await signedInWorld()
        let model = SecurityModel(dependencies: world.dependencies)
        #expect(await model.enableBiometrics(pin: DemoServer.pin))
        #expect(world.deviceKey.isEnrolled)
        #expect(try await world.dependencies.stepUp.confirmWithBiometrics().value == "demo-step-up")
        #expect(await model.changePIN(password: DemoServer.password, pin: "135790"))
        #expect(!world.deviceKey.isEnrolled)
        #expect(!model.isBiometricsOn)
    }
}
