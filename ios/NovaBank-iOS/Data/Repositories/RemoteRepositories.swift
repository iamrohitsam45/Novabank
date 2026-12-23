import Foundation

struct DeviceIdentity: Sendable {
    let store: any SecureStore
    let name: String

    /// A random ID kept in the Keychain. It identifies this install, not the person or hardware.
    var body: DeviceBody {
        if let data = try? store.data(for: .deviceID), let id = String(data: data, encoding: .utf8) { return DeviceBody(deviceId: id, deviceName: name) }
        let id = UUID().uuidString
        try? store.set(Data(id.utf8), for: .deviceID)
        return DeviceBody(deviceId: id, deviceName: name)
    }
}

struct RemoteAuthRepository: AuthRepository {
    let api: APIClient
    let device: DeviceIdentity
    let cache: OfflineCache
    let documents: DocumentStore
    let pinVerifier: PINVerifier
    let deviceKey: any DeviceKeySigning

    func signIn(email: String, password: String) async throws -> SignInResult {
        try await complete(api.send(NovaBankAPI.login(LoginBody(email: email, password: password, device: device.body))))
    }

    func register(fullName: String, email: String, password: String) async throws -> OTPChallenge {
        let response = try await api.send(NovaBankAPI.register(RegisterBody(fullName: fullName, email: email, password: password, device: device.body)))
        guard let challenge = response.challenge else { throw AppError.invalidResponse }
        return challenge.toDomain()
    }

    func verifyOTP(challengeID: String, code: String) async throws -> SessionUser {
        let response = try await api.send(NovaBankAPI.verifyOTP(VerifyOTPBody(challengeId: challengeID, code: code, device: device.body)))
        guard case .signedIn(let user) = try await complete(response) else { throw AppError.invalidResponse }
        return user
    }

    func requestPasswordReset(email: String) async throws -> OTPChallenge {
        try await api.send(NovaBankAPI.forgotPassword(email: email)).challenge.toDomain()
    }

    func resetPassword(challengeID: String, code: String, newPassword: String) async throws {
        _ = try await api.send(NovaBankAPI.resetPassword(challengeID: challengeID, code: code, newPassword: newPassword))
    }

    func signOut() async {
        _ = try? await api.send(NovaBankAPI.logout())
        await eraseLocalData()
    }

    func hasStoredSession() async -> Bool { await api.session.current() != nil }

    private func complete(_ response: SignInDTO) async throws -> SignInResult {
        if let challenge = response.challenge { return .needsOTP(challenge.toDomain()) }
        guard let tokens = response.tokens, let user = response.user else { throw AppError.invalidResponse }
        // Whoever used this device before, nothing of theirs may be visible now.
        await eraseLocalData()
        try await api.session.save(tokens.tokens)
        return .signedIn(user.toDomain())
    }

    private func eraseLocalData() async {
        await api.session.clear()
        await cache.clear()
        documents.clear()
        pinVerifier.erase()
        deviceKey.deleteKey()
    }
}

struct RemoteStepUpRepository: StepUpRepository {
    let api: APIClient
    let deviceKey: any DeviceKeySigning

    func confirm(pin: String) async throws -> StepUpToken {
        StepUpToken(value: try await api.send(NovaBankAPI.stepUp(StepUpBody(method: "PIN", pin: pin))).stepUpToken)
    }

    func confirmWithBiometrics() async throws -> StepUpToken {
        guard deviceKey.isEnrolled else { throw AppError.biometricsUnavailable }
        let challenge = try await api.send(NovaBankAPI.stepUpChallenge()).challenge
        let signature = try await deviceKey.sign(challenge, reason: "Confirm this payment")
        return StepUpToken(value: try await api.send(NovaBankAPI.stepUp(StepUpBody(method: "BIOMETRIC", challenge: challenge, signature: signature))).stepUpToken)
    }

    func enrolBiometrics(pin: String) async throws {
        let publicKey = try deviceKey.createKey()
        do {
            _ = try await api.send(NovaBankAPI.registerDeviceKey(publicKey, pin: pin))
        } catch {
            deviceKey.deleteKey()
            throw error
        }
    }

    func removeBiometrics() async throws {
        deviceKey.deleteKey()
        _ = try await api.send(NovaBankAPI.removeDeviceKey())
    }
}

struct RemoteAccountRepository: AccountRepository {
    let api: APIClient
    let cache: OfflineCache
    let documents: DocumentStore

    /// Network first. The cached copy is used only when the server cannot be reached, and is labelled.
    func dashboard() async throws -> Synced<Dashboard> {
        do {
            let dto = try await api.send(NovaBankAPI.dashboard())
            await cache.save(dto, for: .dashboard)
            return Synced(value: try dto.toDomain(), syncedAt: .now, isFromCache: false)
        } catch let error as AppError where [.offline, .serverUnreachable, .timedOut, .connectionLost].contains(error) {
            guard let cached = await cache.load(DashboardDTO.self, for: .dashboard) else { throw error }
            return Synced(value: try cached.value.toDomain(), syncedAt: cached.savedAt, isFromCache: true)
        }
    }

    func accounts() async throws -> [BankAccount] { try await api.send(NovaBankAPI.accounts()).items.map { try $0.toDomain() } }
    func account(id: String) async throws -> BankAccount { try await api.send(NovaBankAPI.account(id)).toDomain() }
    func openAccount(kind: BankAccount.Kind, nickname: String) async throws -> BankAccount {
        try await api.send(NovaBankAPI.openAccount(OpenAccountBody(type: kind.rawValue, nickname: nickname))).toDomain()
    }
    func rename(id: String, nickname: String) async throws -> BankAccount { try await api.send(NovaBankAPI.updateAccount(id, .init(nickname: nickname))).toDomain() }
    func setStatus(id: String, status: BankAccount.Status) async throws -> BankAccount { try await api.send(NovaBankAPI.updateAccount(id, .init(status: status.rawValue))).toDomain() }
    func setDailyLimit(id: String, limit: Money) async throws -> BankAccount { try await api.send(NovaBankAPI.updateAccount(id, .init(dailyTransferLimitMinor: limit.minor))).toDomain() }
    func statementPDF(id: String, month: String) async throws -> URL {
        try documents.write(await api.data(for: NovaBankAPI.statementPDF(id, month: month)), name: "NovaBank-statement-\(month).pdf")
    }
}

struct RemoteTransferRepository: TransferRepository {
    let api: APIClient

    func lookUp(accountNumber: String) async throws -> AccountHolder {
        let dto = try await api.send(NovaBankAPI.lookUp(AccountNumber.normalise(accountNumber)))
        return AccountHolder(accountNumber: dto.accountNumber, maskedName: dto.name)
    }
    func transfer(_ draft: TransferDraft, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction {
        try await api.send(NovaBankAPI.transfer(draft.body, confirmation, key)).toDomain()
    }
    func status(id: String) async throws -> Transaction { try await api.send(NovaBankAPI.transfer(id)).toDomain() }
    func beneficiaries() async throws -> [Beneficiary] { try await api.send(NovaBankAPI.beneficiaries()).items.map { $0.toDomain() } }
    func addBeneficiary(accountNumber: String, nickname: String?) async throws -> Beneficiary {
        try await api.send(NovaBankAPI.addBeneficiary(BeneficiaryBody(accountNumber: AccountNumber.normalise(accountNumber), nickname: nickname))).toDomain()
    }
    func removeBeneficiary(id: String) async throws { _ = try await api.send(NovaBankAPI.removeBeneficiary(id)) }
    func moneyRequests() async throws -> [MoneyRequest] { try await api.send(NovaBankAPI.moneyRequests()).items.map { try $0.toDomain() } }
    func requestMoney(from accountNumber: String, into accountID: String, amount: Money, note: String?) async throws {
        _ = try await api.send(NovaBankAPI.requestMoney(MoneyRequestBody(payerAccountNumber: AccountNumber.normalise(accountNumber), accountId: accountID, amountMinor: amount.minor, note: note)))
    }
    func declineRequest(id: String) async throws { _ = try await api.send(NovaBankAPI.declineRequest(id)) }
}

struct RemoteTransactionRepository: TransactionRepository {
    static let pageSize = 25
    let api: APIClient
    let cache: OfflineCache
    let documents: DocumentStore

    func transactions(filter: TransactionFilter, cursor: String?) async throws -> Page<Transaction> {
        let page = try await api.send(NovaBankAPI.transactions(Self.query(filter, cursor: cursor)))
        if filter == TransactionFilter(), cursor == nil { await cache.save(page.items, for: .transactions) }
        return Page(items: try page.items.map { try $0.toDomain() }, nextCursor: page.nextCursor)
    }

    func cachedTransactions() async -> Synced<[Transaction]>? {
        guard let cached = await cache.load([TransactionDTO].self, for: .transactions), let items = try? cached.value.map({ try $0.toDomain() }) else { return nil }
        return Synced(value: items, syncedAt: cached.savedAt, isFromCache: true)
    }

    func transaction(id: String) async throws -> Transaction { try await api.send(NovaBankAPI.transaction(id)).toDomain() }
    func receiptPDF(id: String) async throws -> URL { try documents.write(await api.data(for: NovaBankAPI.receiptPDF(id)), name: "NovaBank-receipt-\(id.prefix(8)).pdf") }
    func search(query: String) async throws -> [Transaction] { try await api.send(NovaBankAPI.search(query)).items.map { try $0.toDomain() } }

    static func query(_ filter: TransactionFilter, cursor: String?) -> [String: String] {
        var query = ["limit": "\(pageSize)"]
        query["cursor"] = cursor
        query["accountId"] = filter.accountID
        query["cardId"] = filter.cardID
        query["direction"] = filter.direction?.rawValue
        query["category"] = filter.category?.rawValue
        query["status"] = filter.status?.rawValue
        query["from"] = filter.from.map(APIDate.string)
        query["to"] = filter.to.map(APIDate.string)
        let search = filter.search.trimmingCharacters(in: .whitespaces)
        query["search"] = search.isEmpty ? nil : search
        return query
    }
}

enum APIDate {
    /// The calendar day the person picked, in their own time zone.
    static func string(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct RemoteCardRepository: CardRepository {
    let api: APIClient
    func cards() async throws -> [VirtualCard] { try await api.send(NovaBankAPI.cards()).items.map { $0.toDomain() } }
    func createCard(accountID: String) async throws -> VirtualCard { try await api.send(NovaBankAPI.createCard(accountID: accountID)).toDomain() }
    func setFrozen(id: String, _ frozen: Bool) async throws -> VirtualCard { try await api.send(NovaBankAPI.setFrozen(id, frozen)).toDomain() }
    func setLimits(id: String, perTransaction: Money, monthly: Money) async throws -> VirtualCard {
        try await api.send(NovaBankAPI.cardLimits(id, CardLimitsBody(perTransactionLimitMinor: perTransaction.minor, monthlyLimitMinor: monthly.minor))).toDomain()
    }
    func setControls(id: String, online: Bool, international: Bool) async throws -> VirtualCard {
        try await api.send(NovaBankAPI.cardControls(id, CardControlsBody(onlineEnabled: online, internationalEnabled: international))).toDomain()
    }
    func replace(id: String) async throws -> VirtualCard { try await api.send(NovaBankAPI.replaceCard(id)).toDomain() }
    func simulatePurchase(id: String, _ purchase: CardPurchase, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction {
        let body = PurchaseBody(merchant: purchase.merchant, amountMinor: purchase.amount.minor, category: purchase.category.rawValue, channel: purchase.isOnline ? "ONLINE" : "IN_STORE", international: purchase.isInternational)
        return try await api.send(NovaBankAPI.purchase(id, body, confirmation, key)).toDomain()
    }
}

struct RemotePlanningRepository: PlanningRepository {
    let api: APIClient
    func overview(month: String) async throws -> SpendingOverview { try await api.send(NovaBankAPI.overview(month: month)).toDomain() }
    func trend(months: Int) async throws -> [MonthlyFlow] {
        try await api.send(NovaBankAPI.trend(months: months)).items.map { MonthlyFlow(month: $0.month, income: Money(minor: $0.incomeMinor), expenses: Money(minor: $0.expensesMinor)) }
    }
    func setBudget(category: TransactionCategory, limit: Money) async throws { _ = try await api.send(NovaBankAPI.setBudget(category.rawValue, limitMinor: limit.minor)) }
    func removeBudget(category: TransactionCategory) async throws { _ = try await api.send(NovaBankAPI.removeBudget(category.rawValue)) }
    func insights() async throws -> InsightReport { try await api.send(NovaBankAPI.insights()).toDomain() }
    func goals() async throws -> [SavingsGoal] { try await api.send(NovaBankAPI.goals()).items.map { $0.toDomain() } }
    func createGoal(name: String, kind: SavingsGoal.Kind, target: Money, date: Date) async throws -> SavingsGoal {
        try await api.send(NovaBankAPI.createGoal(GoalBody(name: name, kind: kind.rawValue, targetMinor: target.minor, targetDate: APIDate.string(date)))).toDomain()
    }
    func deleteGoal(id: String) async throws { _ = try await api.send(NovaBankAPI.deleteGoal(id)) }
    func moveGoalMoney(_ move: GoalMove, confirmation: StepUpToken, key: IdempotencyKey) async throws -> SavingsGoal {
        try await api.send(NovaBankAPI.moveGoalMoney(move, confirmation, key)).goal.toDomain()
    }
}

struct RemoteBillRepository: BillRepository {
    let api: APIClient
    func billers(category: BillerCategory) async throws -> [Biller] { try await api.send(NovaBankAPI.billers(category.rawValue)).items.map { $0.toDomain() } }
    func savedBillers() async throws -> [SavedBiller] { try await api.send(NovaBankAPI.savedBillers()).items.map { $0.toDomain() } }
    func saveBiller(billerID: String, consumerNumber: String, nickname: String, dueDay: Int?, typicalAmount: Money?) async throws -> SavedBiller {
        try await api.send(NovaBankAPI.saveBiller(SaveBillerBody(billerId: billerID, consumerNumber: consumerNumber, nickname: nickname, dueDay: dueDay, typicalAmountMinor: typicalAmount?.minor))).toDomain()
    }
    func removeSavedBiller(id: String) async throws { _ = try await api.send(NovaBankAPI.removeSavedBiller(id)) }
    func pay(_ bill: BillDraft, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction {
        let body = PayBillBody(billerId: bill.billerID, consumerNumber: bill.consumerNumber, accountId: bill.accountID, amountMinor: bill.amount.minor, savedBillerId: bill.savedBillerID)
        return try await api.send(NovaBankAPI.payBill(body, confirmation, key)).toDomain()
    }
    func history() async throws -> [BillPaymentRecord] { try await api.send(NovaBankAPI.billHistory()).items.map { try $0.toDomain() } }
}

struct RemoteNotificationRepository: NotificationRepository {
    let api: APIClient
    func feed(cursor: String?) async throws -> NotificationFeed {
        let dto = try await api.send(NovaBankAPI.notifications(cursor: cursor))
        return NotificationFeed(page: Page(items: dto.items.map { $0.toDomain() }, nextCursor: dto.nextCursor), unreadCount: dto.unreadCount)
    }
    func markRead(id: String) async throws { _ = try await api.send(NovaBankAPI.markRead(id)) }
    func markAllRead() async throws { _ = try await api.send(NovaBankAPI.markAllRead()) }
    func registerPushToken(_ token: String) async throws { _ = try await api.send(NovaBankAPI.pushToken(token)) }
}

struct RemoteProfileRepository: ProfileRepository {
    let api: APIClient
    func profile() async throws -> UserProfile { try await api.send(NovaBankAPI.profile()).toDomain() }
    func update(_ changes: ProfileChanges) async throws -> UserProfile { try await api.send(NovaBankAPI.updateProfile(changes)).toDomain() }
    func changePassword(current: String, new: String) async throws { _ = try await api.send(NovaBankAPI.changePassword(current: current, new: new)) }
    func setPIN(password: String, pin: String) async throws { _ = try await api.send(NovaBankAPI.setPIN(password: password, pin: pin)) }
    func deleteAccount(password: String) async throws { _ = try await api.send(NovaBankAPI.deleteAccount(password: password)) }
    func sessions() async throws -> [DeviceSession] {
        try await api.send(NovaBankAPI.sessions()).items.map { DeviceSession(id: $0.id, deviceName: $0.deviceName, lastSeenAt: $0.lastSeenAt, isCurrent: $0.isCurrent) }
    }
    func revokeSession(id: String) async throws { _ = try await api.send(NovaBankAPI.revokeSession(id)) }
    func revokeOtherSessions() async throws -> Int { try await api.send(NovaBankAPI.revokeOthers()).revoked }
}
