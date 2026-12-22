import Foundation

struct BankAccount: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case savings = "SAVINGS", current = "CURRENT"
        var title: String { self == .savings ? "Savings" : "Current" }
    }
    enum Status: String, Sendable {
        case active = "ACTIVE", frozen = "FROZEN", closed = "CLOSED"
    }

    let id: String
    let kind: Kind
    let nickname: String
    let accountNumber: String
    let status: Status
    let available: Money
    let ledger: Money
    let dailyTransferLimit: Money
    let createdAt: Date

    var held: Money { ledger - available }
    var maskedNumber: String { "•••• \(accountNumber.suffix(4))" }
}

enum TransactionCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case shopping = "SHOPPING", food = "FOOD", travel = "TRAVEL", bills = "BILLS", entertainment = "ENTERTAINMENT"
    case healthcare = "HEALTHCARE", salary = "SALARY", transfers = "TRANSFERS", others = "OTHERS"

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .shopping: "bag.fill"
        case .food: "fork.knife"
        case .travel: "car.fill"
        case .bills: "doc.text.fill"
        case .entertainment: "film.fill"
        case .healthcare: "cross.case.fill"
        case .salary: "briefcase.fill"
        case .transfers: "arrow.left.arrow.right"
        case .others: "square.grid.2x2.fill"
        }
    }
    /// Categories that make sense for budgets and card payments.
    static let spending: [TransactionCategory] = allCases.filter { $0 != .salary && $0 != .transfers }
}

struct Transaction: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case deposit = "DEPOSIT", transfer = "TRANSFER", billPayment = "BILL_PAYMENT", cardPurchase = "CARD_PURCHASE"
        case goalContribution = "GOAL_CONTRIBUTION", goalWithdrawal = "GOAL_WITHDRAWAL"
    }
    enum Status: String, CaseIterable, Sendable {
        case pending = "PENDING", completed = "COMPLETED", failed = "FAILED"
        var title: String { rawValue.capitalized }
    }
    enum Direction: String, Sendable {
        case credit = "CREDIT", debit = "DEBIT", between = "INTERNAL"
    }

    let id: String
    let reference: String
    let kind: Kind
    let status: Status
    let category: TransactionCategory
    let direction: Direction
    let amount: Money
    let title: String
    let remarks: String?
    let counterparty: String?
    let failureCode: String?
    let settlesAt: Date?
    let createdAt: Date

    var signedAmount: String {
        switch direction {
        case .credit: "+\(amount.formatted)"
        case .debit: "-\(amount.formatted)"
        case .between: amount.formatted
        }
    }

    /// What the row says: incoming money is described by who sent it.
    var displayTitle: String {
        direction == .credit && kind == .transfer ? "From \(counterparty ?? "NovaBank customer")" : title
    }

    var accessibilityText: String {
        let verb = switch direction {
        case .credit: "received"
        case .debit: "paid"
        case .between: "moved"
        }
        let state = status == .completed ? "" : ", \(status.title.lowercased())"
        return "\(displayTitle), \(amount.spoken) \(verb)\(state), \(createdAt.formatted(date: .abbreviated, time: .omitted))"
    }
}

struct TransactionFilter: Equatable, Sendable {
    var accountID: String?
    var cardID: String?
    var direction: Transaction.Direction?
    var category: TransactionCategory?
    var status: Transaction.Status?
    var from: Date?
    var to: Date?
    var search = ""

    /// Filters the user chose, not the fixed account or card scope.
    var activeCount: Int {
        [direction != nil, category != nil, status != nil, from != nil || to != nil].filter { $0 }.count
    }
}

struct Page<Item: Sendable>: Sendable {
    let items: [Item]
    let nextCursor: String?
}

struct VirtualCard: Identifiable, Hashable, Sendable {
    let id: String
    let accountID: String
    let maskedNumber: String
    let cardholder: String
    let expiry: String
    let isFrozen: Bool
    let perTransactionLimit: Money
    let monthlyLimit: Money
    let onlineEnabled: Bool
    let internationalEnabled: Bool
}

struct CardPurchase: Equatable, Sendable {
    var merchant: String
    var amount: Money
    var category: TransactionCategory
    var isOnline: Bool
    var isInternational: Bool
}

struct Beneficiary: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let nickname: String?
    let accountNumber: String

    var displayName: String { nickname ?? name }
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

struct MoneyRequest: Identifiable, Hashable, Sendable {
    enum Status: String, Sendable { case pending = "PENDING", paid = "PAID", declined = "DECLINED" }
    let id: String
    let isIncoming: Bool
    let status: Status
    let amount: Money
    let note: String?
    let counterparty: String
    /// Where to send the money. Present only on incoming requests.
    let accountNumber: String?
    let createdAt: Date
}

struct AccountHolder: Equatable, Sendable {
    let accountNumber: String
    let maskedName: String
}

struct Dashboard: Equatable, Sendable {
    let fullName: String
    let totalAvailable: Money
    let savings: Money
    let current: Money
    let accounts: [BankAccount]
    let card: VirtualCard?
    let recentTransactions: [Transaction]
    let income: Money
    let expenses: Money
    let topCategories: [CategorySpending]
    let unreadCount: Int

    var firstName: String { fullName.split(separator: " ").first.map(String.init) ?? fullName }
}
