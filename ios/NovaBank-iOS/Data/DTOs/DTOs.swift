import Foundation

// Wire formats, exactly as the API sends them. They are Codable because the offline cache
// stores them again. Entities never see JSON, and DTOs never reach a view.

struct ListDTO<Item: Codable & Sendable>: Codable, Sendable {
    let items: [Item]
    var nextCursor: String?
}

struct AccountDTO: Codable, Sendable {
    let id, type, nickname, accountNumber, status: String
    let availableMinor, ledgerMinor, dailyTransferLimitMinor: Int64
    let createdAt: Date
}

struct TransactionDTO: Codable, Sendable {
    let id, reference, type, status, category, direction, description: String
    let amountMinor: Int64
    let remarks, counterpartyName, failureCode: String?
    let settlesAt: Date?
    let createdAt: Date
}

struct CardDTO: Codable, Sendable {
    let id, accountId, maskedNumber, cardholderName, status: String
    let expiryMonth, expiryYear: Int
    let perTransactionLimitMinor, monthlyLimitMinor: Int64
    let onlineEnabled, internationalEnabled: Bool
}

struct CategoryDTO: Codable, Sendable {
    let category: String
    let amountMinor, previousMinor: Int64
    let transactionCount, percentage: Int
}

struct DashboardDTO: Codable, Sendable {
    let fullName: String
    let totalAvailableMinor, savingsMinor, currentMinor, incomeMinor, expensesMinor: Int64
    let accounts: [AccountDTO]
    let card: CardDTO?
    let recentTransactions: [TransactionDTO]
    let topCategories: [CategoryDTO]
    let unreadCount: Int
}

struct OverviewDTO: Codable, Sendable {
    struct Week: Codable, Sendable { let week: Int; let amountMinor: Int64 }
    struct Budget: Codable, Sendable { let category: String; let limitMinor, spentMinor: Int64; let percentage: Int }
    let month: String
    let incomeMinor, expensesMinor, previousExpensesMinor: Int64
    let savingsPercentage: Int
    let highestCategory: String?
    let categories: [CategoryDTO]
    let weekly: [Week]
    let budgets: [Budget]
}

struct TrendDTO: Codable, Sendable { let month: String; let incomeMinor, expensesMinor: Int64 }

struct GoalDTO: Codable, Sendable {
    let id, name, kind, targetDate: String
    let targetMinor, savedMinor, suggestedMonthlyMinor: Int64
}
struct GoalMoveDTO: Codable, Sendable { let goal: GoalDTO }

struct BillerDTO: Codable, Sendable { let id, name, category: String }
struct SavedBillerDTO: Codable, Sendable {
    let id, nickname, consumerNumber: String
    let biller: BillerDTO
    let dueDay: Int?
    let nextDueDate: String?
    let typicalAmountMinor: Int64?
}
struct BillPaymentDTO: Codable, Sendable {
    let id, consumerNumber: String
    let biller: BillerDTO
    let transaction: TransactionDTO
}

struct InsightsDTO: Codable, Sendable {
    struct Item: Codable, Sendable { let kind, title, detail: String; let category: String? }
    let source: String
    let narrative: String?
    let insights: [Item]
}

struct BeneficiaryDTO: Codable, Sendable { let id, name, accountNumber: String; let nickname: String? }
struct MoneyRequestDTO: Codable, Sendable {
    let id, direction, status, counterpartyName: String
    let amountMinor: Int64
    let note, accountNumber: String?
    let createdAt: Date
}
struct HolderDTO: Codable, Sendable { let accountNumber, name: String }

struct NotificationDTO: Codable, Sendable {
    let id, type, title, body: String
    let link: String?
    let isRead: Bool
    let createdAt: Date
}
struct NotificationFeedDTO: Codable, Sendable { let items: [NotificationDTO]; let nextCursor: String?; let unreadCount: Int }

struct ProfileDTO: Codable, Sendable {
    let id, email, fullName, theme, language: String
    let phone, city: String?
    let hasPin, loginAlerts, transactionAlerts, reminderAlerts, hideBalances, aiInsightsEnabled: Bool
}
struct SessionDTO: Codable, Sendable { let id, deviceName: String; let lastSeenAt: Date; let isCurrent: Bool }
struct RevokedDTO: Codable, Sendable { let revoked: Int }

struct ChallengeDTO: Decodable, Sendable { let challengeId: String; let expiresAt: Date; let demoCode: String? }
struct UserDTO: Decodable, Sendable { let id, email, fullName: String; let hasPin: Bool }
/// Either tokens and a user, or an OTP challenge.
struct SignInDTO: Decodable, Sendable {
    let status: String
    let tokens: TokensDTO?
    let user: UserDTO?
    let challenge: ChallengeDTO?
}
struct ResetChallengeDTO: Decodable, Sendable { let challenge: ChallengeDTO }
struct StepUpChallengeDTO: Decodable, Sendable { let challenge: String }
struct StepUpDTO: Decodable, Sendable { let stepUpToken: String }

// Request bodies

struct DeviceBody: Encodable, Sendable { let deviceId, deviceName: String }
struct LoginBody: Encodable, Sendable { let email, password: String; let device: DeviceBody }
struct RegisterBody: Encodable, Sendable { let fullName, email, password: String; let device: DeviceBody }
struct VerifyOTPBody: Encodable, Sendable { let challengeId, code: String; let device: DeviceBody }
struct StepUpBody: Encodable, Sendable { let method: String; var pin, challenge, signature: String? }
struct OpenAccountBody: Encodable, Sendable { let type, nickname: String }
struct AccountChangesBody: Encodable, Sendable { var nickname, status: String?; var dailyTransferLimitMinor: Int64? }

struct TransferBody: Encodable, Sendable {
    struct Destination: Encodable, Sendable { let kind: String; var accountId, beneficiaryId, accountNumber: String? }
    let sourceAccountId: String
    let destination: Destination
    let amountMinor: Int64
    let remarks, moneyRequestId: String?
}
struct BeneficiaryBody: Encodable, Sendable { let accountNumber: String; let nickname: String? }
struct MoneyRequestBody: Encodable, Sendable { let payerAccountNumber, accountId: String; let amountMinor: Int64; let note: String? }
struct CardLimitsBody: Encodable, Sendable { let perTransactionLimitMinor, monthlyLimitMinor: Int64 }
struct CardControlsBody: Encodable, Sendable { let onlineEnabled, internationalEnabled: Bool }
struct PurchaseBody: Encodable, Sendable { let merchant: String; let amountMinor: Int64; let category, channel: String; let international: Bool }
struct GoalBody: Encodable, Sendable { let name, kind: String; let targetMinor: Int64; let targetDate: String }
struct AmountBody: Encodable, Sendable { let accountId: String; let amountMinor: Int64 }
struct SaveBillerBody: Encodable, Sendable { let billerId, consumerNumber, nickname: String; let dueDay: Int?; let typicalAmountMinor: Int64? }
struct PayBillBody: Encodable, Sendable { let billerId, consumerNumber, accountId: String; let amountMinor: Int64; let savedBillerId: String? }

struct ProfileChangesBody: Encodable, Sendable {
    let changes: ProfileChanges
    private enum Keys: String, CodingKey {
        case fullName, phone, city, theme, language, loginAlerts, transactionAlerts, reminderAlerts, hideBalances, aiInsightsEnabled
    }
    /// Unset fields are left out; phone and city can also be sent as an explicit null.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encodeIfPresent(changes.fullName, forKey: .fullName)
        if let phone = changes.phone { try container.encode(phone, forKey: .phone) }
        if let city = changes.city { try container.encode(city, forKey: .city) }
        try container.encodeIfPresent(changes.theme?.rawValue, forKey: .theme)
        try container.encodeIfPresent(changes.language?.rawValue, forKey: .language)
        try container.encodeIfPresent(changes.loginAlerts, forKey: .loginAlerts)
        try container.encodeIfPresent(changes.transactionAlerts, forKey: .transactionAlerts)
        try container.encodeIfPresent(changes.reminderAlerts, forKey: .reminderAlerts)
        try container.encodeIfPresent(changes.hideBalances, forKey: .hideBalances)
        try container.encodeIfPresent(changes.aiInsightsEnabled, forKey: .aiInsightsEnabled)
    }
}
