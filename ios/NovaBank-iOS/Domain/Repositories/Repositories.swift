import Foundation

/// A value plus where it came from, so the UI can mark stale balances.
struct Synced<Value: Sendable>: Sendable {
    let value: Value
    let syncedAt: Date
    let isFromCache: Bool
}
extension Synced: Equatable where Value: Equatable {}

protocol AuthRepository: Sendable {
    func signIn(email: String, password: String) async throws -> SignInResult
    func register(fullName: String, email: String, password: String) async throws -> OTPChallenge
    func verifyOTP(challengeID: String, code: String) async throws -> SessionUser
    func requestPasswordReset(email: String) async throws -> OTPChallenge
    func resetPassword(challengeID: String, code: String, newPassword: String) async throws
    /// Ends the server session if reachable, and always erases local credentials.
    func signOut() async
    func hasStoredSession() async -> Bool
}

protocol StepUpRepository: Sendable {
    func confirm(pin: String) async throws -> StepUpToken
    func confirmWithBiometrics() async throws -> StepUpToken
    func enrolBiometrics(pin: String) async throws
    func removeBiometrics() async throws
}

protocol AccountRepository: Sendable {
    func dashboard() async throws -> Synced<Dashboard>
    func accounts() async throws -> [BankAccount]
    func account(id: String) async throws -> BankAccount
    func openAccount(kind: BankAccount.Kind, nickname: String) async throws -> BankAccount
    func rename(id: String, nickname: String) async throws -> BankAccount
    func setStatus(id: String, status: BankAccount.Status) async throws -> BankAccount
    func setDailyLimit(id: String, limit: Money) async throws -> BankAccount
    /// Writes the PDF to a protected temporary file.
    func statementPDF(id: String, month: String) async throws -> URL
}

protocol TransferRepository: Sendable {
    func lookUp(accountNumber: String) async throws -> AccountHolder
    func transfer(_ draft: TransferDraft, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction
    func status(id: String) async throws -> Transaction
    func beneficiaries() async throws -> [Beneficiary]
    func addBeneficiary(accountNumber: String, nickname: String?) async throws -> Beneficiary
    func removeBeneficiary(id: String) async throws
    func moneyRequests() async throws -> [MoneyRequest]
    func requestMoney(from accountNumber: String, into accountID: String, amount: Money, note: String?) async throws
    func declineRequest(id: String) async throws
}

protocol TransactionRepository: Sendable {
    func transactions(filter: TransactionFilter, cursor: String?) async throws -> Page<Transaction>
    /// The most recent transactions saved on this device, for offline reading.
    func cachedTransactions() async -> Synced<[Transaction]>?
    func transaction(id: String) async throws -> Transaction
    func receiptPDF(id: String) async throws -> URL
    func search(query: String) async throws -> [Transaction]
}

protocol CardRepository: Sendable {
    func cards() async throws -> [VirtualCard]
    func createCard(accountID: String) async throws -> VirtualCard
    func setFrozen(id: String, _ frozen: Bool) async throws -> VirtualCard
    func setLimits(id: String, perTransaction: Money, monthly: Money) async throws -> VirtualCard
    func setControls(id: String, online: Bool, international: Bool) async throws -> VirtualCard
    func replace(id: String) async throws -> VirtualCard
    func simulatePurchase(id: String, _ purchase: CardPurchase, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction
}

protocol PlanningRepository: Sendable {
    func overview(month: String) async throws -> SpendingOverview
    func trend(months: Int) async throws -> [MonthlyFlow]
    func setBudget(category: TransactionCategory, limit: Money) async throws
    func removeBudget(category: TransactionCategory) async throws
    func insights() async throws -> InsightReport
    func goals() async throws -> [SavingsGoal]
    func createGoal(name: String, kind: SavingsGoal.Kind, target: Money, date: Date) async throws -> SavingsGoal
    func deleteGoal(id: String) async throws
    func moveGoalMoney(_ move: GoalMove, confirmation: StepUpToken, key: IdempotencyKey) async throws -> SavingsGoal
}

struct GoalMove: Equatable, Sendable {
    enum Direction: String, Sendable { case contribute, withdraw }
    let goalID: String
    let accountID: String
    let amount: Money
    let direction: Direction
}

protocol BillRepository: Sendable {
    func billers(category: BillerCategory) async throws -> [Biller]
    func savedBillers() async throws -> [SavedBiller]
    func saveBiller(billerID: String, consumerNumber: String, nickname: String, dueDay: Int?, typicalAmount: Money?) async throws -> SavedBiller
    func removeSavedBiller(id: String) async throws
    func pay(_ bill: BillDraft, confirmation: StepUpToken, key: IdempotencyKey) async throws -> Transaction
    func history() async throws -> [BillPaymentRecord]
}

struct BillDraft: Equatable, Sendable {
    let billerID: String
    let savedBillerID: String?
    let consumerNumber: String
    let accountID: String
    let amount: Money
}

protocol NotificationRepository: Sendable {
    func feed(cursor: String?) async throws -> NotificationFeed
    func markRead(id: String) async throws
    func markAllRead() async throws
    func registerPushToken(_ token: String) async throws
}

protocol ProfileRepository: Sendable {
    func profile() async throws -> UserProfile
    func update(_ changes: ProfileChanges) async throws -> UserProfile
    func changePassword(current: String, new: String) async throws
    func setPIN(password: String, pin: String) async throws
    func deleteAccount(password: String) async throws
    func sessions() async throws -> [DeviceSession]
    func revokeSession(id: String) async throws
    func revokeOtherSessions() async throws -> Int
}
