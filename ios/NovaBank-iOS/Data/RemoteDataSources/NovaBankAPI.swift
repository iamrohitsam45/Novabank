import Foundation

/// Every endpoint the app uses, in one place.
enum NovaBankAPI {
    // Authentication
    static func login(_ body: LoginBody) -> Endpoint<SignInDTO> { .init(method: .post, path: "/auth/login", body: body, requiresAuth: false) }
    static func register(_ body: RegisterBody) -> Endpoint<SignInDTO> { .init(method: .post, path: "/auth/register", body: body, requiresAuth: false) }
    static func verifyOTP(_ body: VerifyOTPBody) -> Endpoint<SignInDTO> { .init(method: .post, path: "/auth/verify-otp", body: body, requiresAuth: false) }
    static func forgotPassword(email: String) -> Endpoint<ResetChallengeDTO> { .init(method: .post, path: "/auth/forgot-password", body: ["email": email], requiresAuth: false) }
    static func resetPassword(challengeID: String, code: String, newPassword: String) -> Endpoint<NoContent> {
        .init(method: .post, path: "/auth/reset-password", body: ["challengeId": challengeID, "code": code, "newPassword": newPassword], requiresAuth: false)
    }
    static func logout() -> Endpoint<NoContent> { .init(method: .post, path: "/auth/logout") }
    static func stepUp(_ body: StepUpBody) -> Endpoint<StepUpDTO> { .init(method: .post, path: "/auth/step-up", body: body) }
    static func stepUpChallenge() -> Endpoint<StepUpChallengeDTO> { .init(method: .post, path: "/auth/step-up/challenge") }
    static func registerDeviceKey(_ publicKey: String, pin: String) -> Endpoint<NoContent> { .init(method: .put, path: "/auth/device-key", body: ["publicKey": publicKey, "pin": pin]) }
    static func removeDeviceKey() -> Endpoint<NoContent> { .init(method: .delete, path: "/auth/device-key") }

    // Accounts
    static func dashboard() -> Endpoint<DashboardDTO> { .init(path: "/dashboard") }
    static func accounts() -> Endpoint<ListDTO<AccountDTO>> { .init(path: "/accounts") }
    static func account(_ id: String) -> Endpoint<AccountDTO> { .init(path: "/accounts/\(id)") }
    static func openAccount(_ body: OpenAccountBody) -> Endpoint<AccountDTO> { .init(method: .post, path: "/accounts", body: body) }
    static func updateAccount(_ id: String, _ body: AccountChangesBody) -> Endpoint<AccountDTO> { .init(method: .patch, path: "/accounts/\(id)", body: body) }
    static func lookUp(_ number: String) -> Endpoint<HolderDTO> { .init(path: "/accounts/lookup", query: ["accountNumber": number]) }
    static func statementPDF(_ id: String, month: String) -> Endpoint<Data> { .init(path: "/accounts/\(id)/statement", query: ["month": month, "format": "pdf"]) }

    // Transfers
    static func transfer(_ body: TransferBody, _ confirmation: StepUpToken, _ key: IdempotencyKey) -> Endpoint<TransactionDTO> { .money("/transfers", body: body, confirmation: confirmation, key: key) }
    static func transfer(_ id: String) -> Endpoint<TransactionDTO> { .init(path: "/transfers/\(id)") }
    static func beneficiaries() -> Endpoint<ListDTO<BeneficiaryDTO>> { .init(path: "/beneficiaries") }
    static func addBeneficiary(_ body: BeneficiaryBody) -> Endpoint<BeneficiaryDTO> { .init(method: .post, path: "/beneficiaries", body: body) }
    static func removeBeneficiary(_ id: String) -> Endpoint<NoContent> { .init(method: .delete, path: "/beneficiaries/\(id)") }
    static func moneyRequests() -> Endpoint<ListDTO<MoneyRequestDTO>> { .init(path: "/money-requests") }
    static func requestMoney(_ body: MoneyRequestBody) -> Endpoint<NoContent> { .init(method: .post, path: "/money-requests", body: body) }
    static func declineRequest(_ id: String) -> Endpoint<NoContent> { .init(method: .post, path: "/money-requests/\(id)/decline") }

    // Transactions
    static func transactions(_ query: [String: String]) -> Endpoint<ListDTO<TransactionDTO>> { .init(path: "/transactions", query: query) }
    static func transaction(_ id: String) -> Endpoint<TransactionDTO> { .init(path: "/transactions/\(id)") }
    static func receiptPDF(_ id: String) -> Endpoint<Data> { .init(path: "/transactions/\(id)/receipt", query: ["format": "pdf"]) }
    static func search(_ query: String) -> Endpoint<ListDTO<TransactionDTO>> { .init(method: .post, path: "/insights/search", body: ["query": query]) }

    // Cards
    static func cards() -> Endpoint<ListDTO<CardDTO>> { .init(path: "/cards") }
    static func createCard(accountID: String) -> Endpoint<CardDTO> { .init(method: .post, path: "/cards", body: ["accountId": accountID]) }
    static func setFrozen(_ id: String, _ frozen: Bool) -> Endpoint<CardDTO> { .init(method: .patch, path: "/cards/\(id)/\(frozen ? "freeze" : "unfreeze")") }
    static func cardLimits(_ id: String, _ body: CardLimitsBody) -> Endpoint<CardDTO> { .init(method: .patch, path: "/cards/\(id)/limits", body: body) }
    static func cardControls(_ id: String, _ body: CardControlsBody) -> Endpoint<CardDTO> { .init(method: .patch, path: "/cards/\(id)/controls", body: body) }
    static func replaceCard(_ id: String) -> Endpoint<CardDTO> { .init(method: .post, path: "/cards/\(id)/replace") }
    static func purchase(_ id: String, _ body: PurchaseBody, _ confirmation: StepUpToken, _ key: IdempotencyKey) -> Endpoint<TransactionDTO> {
        .money("/cards/\(id)/simulate-purchase", body: body, confirmation: confirmation, key: key)
    }

    // Planning
    static func overview(month: String) -> Endpoint<OverviewDTO> { .init(path: "/analytics/overview", query: ["month": month]) }
    static func trend(months: Int) -> Endpoint<ListDTO<TrendDTO>> { .init(path: "/analytics/trend", query: ["months": "\(months)"]) }
    static func setBudget(_ category: String, limitMinor: Int64) -> Endpoint<NoContent> { .init(method: .put, path: "/budgets/\(category)", body: ["limitMinor": limitMinor]) }
    static func removeBudget(_ category: String) -> Endpoint<NoContent> { .init(method: .delete, path: "/budgets/\(category)") }
    static func insights() -> Endpoint<InsightsDTO> { .init(path: "/insights") }
    static func goals() -> Endpoint<ListDTO<GoalDTO>> { .init(path: "/goals") }
    static func createGoal(_ body: GoalBody) -> Endpoint<GoalDTO> { .init(method: .post, path: "/goals", body: body) }
    static func deleteGoal(_ id: String) -> Endpoint<NoContent> { .init(method: .delete, path: "/goals/\(id)") }
    static func moveGoalMoney(_ move: GoalMove, _ confirmation: StepUpToken, _ key: IdempotencyKey) -> Endpoint<GoalMoveDTO> {
        .money("/goals/\(move.goalID)/\(move.direction.rawValue)", body: AmountBody(accountId: move.accountID, amountMinor: move.amount.minor), confirmation: confirmation, key: key)
    }

    // Bills
    static func billers(_ category: String) -> Endpoint<ListDTO<BillerDTO>> { .init(path: "/billers", query: ["category": category]) }
    static func savedBillers() -> Endpoint<ListDTO<SavedBillerDTO>> { .init(path: "/billers/saved") }
    static func saveBiller(_ body: SaveBillerBody) -> Endpoint<SavedBillerDTO> { .init(method: .post, path: "/billers/saved", body: body) }
    static func removeSavedBiller(_ id: String) -> Endpoint<NoContent> { .init(method: .delete, path: "/billers/saved/\(id)") }
    static func payBill(_ body: PayBillBody, _ confirmation: StepUpToken, _ key: IdempotencyKey) -> Endpoint<TransactionDTO> { .money("/bill-payments", body: body, confirmation: confirmation, key: key) }
    static func billHistory() -> Endpoint<ListDTO<BillPaymentDTO>> { .init(path: "/bill-payments") }

    // Notifications, profile, sessions
    static func notifications(cursor: String?) -> Endpoint<NotificationFeedDTO> { .init(path: "/notifications", query: cursor.map { ["cursor": $0] } ?? [:]) }
    static func markRead(_ id: String) -> Endpoint<NoContent> { .init(method: .patch, path: "/notifications/\(id)/read") }
    static func markAllRead() -> Endpoint<NoContent> { .init(method: .post, path: "/notifications/read-all") }
    static func pushToken(_ token: String) -> Endpoint<NoContent> { .init(method: .put, path: "/sessions/current/push-token", body: ["pushToken": token]) }
    static func profile() -> Endpoint<ProfileDTO> { .init(path: "/profile") }
    static func updateProfile(_ changes: ProfileChanges) -> Endpoint<ProfileDTO> { .init(method: .patch, path: "/profile", body: ProfileChangesBody(changes: changes)) }
    static func changePassword(current: String, new: String) -> Endpoint<NoContent> { .init(method: .post, path: "/profile/password", body: ["currentPassword": current, "newPassword": new]) }
    static func setPIN(password: String, pin: String) -> Endpoint<NoContent> { .init(method: .put, path: "/profile/pin", body: ["password": password, "pin": pin]) }
    static func deleteAccount(password: String) -> Endpoint<NoContent> { .init(method: .post, path: "/profile/delete", body: ["password": password]) }
    static func sessions() -> Endpoint<ListDTO<SessionDTO>> { .init(path: "/sessions") }
    static func revokeSession(_ id: String) -> Endpoint<NoContent> { .init(method: .delete, path: "/sessions/\(id)") }
    static func revokeOthers() -> Endpoint<RevokedDTO> { .init(method: .post, path: "/sessions/revoke-others") }
}
