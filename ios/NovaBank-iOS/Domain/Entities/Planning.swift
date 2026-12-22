import Foundation

struct CategorySpending: Identifiable, Hashable, Sendable {
    let category: TransactionCategory
    let amount: Money
    let previous: Money
    let count: Int
    let percentage: Int
    var id: String { category.rawValue }
}

struct BudgetProgress: Identifiable, Hashable, Sendable {
    let category: TransactionCategory
    let limit: Money
    let spent: Money
    let percentage: Int
    var id: String { category.rawValue }
    var fraction: Double { min(1, Double(percentage) / 100) }
    var isOver: Bool { spent > limit }
}

struct WeeklySpending: Identifiable, Hashable, Sendable {
    let week: Int
    let amount: Money
    var id: Int { week }
}

struct SpendingOverview: Equatable, Sendable {
    /// `2026-12`
    let month: String
    let income: Money
    let expenses: Money
    let previousExpenses: Money
    let savingsPercentage: Int
    let highestCategory: TransactionCategory?
    let categories: [CategorySpending]
    let weekly: [WeeklySpending]
    let budgets: [BudgetProgress]
}

struct MonthlyFlow: Identifiable, Hashable, Sendable {
    let month: String
    let income: Money
    let expenses: Money
    var id: String { month }
    var label: String { MonthLabel.short(month) }
}

/// Turns the API's `2026-12` into `Dec` or `December 2026`.
enum MonthLabel {
    static func date(_ month: String) -> Date? {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 15))
    }
    static func short(_ month: String) -> String { date(month)?.formatted(.dateTime.month(.abbreviated)) ?? month }
    static func long(_ month: String) -> String { date(month)?.formatted(.dateTime.month(.wide).year()) ?? month }

    /// The current bank month and the ones before it, newest first.
    static func recent(_ count: Int, now: Date = .now) -> [String] {
        (0..<count).compactMap { offset in
            calendar.date(byAdding: .month, value: -offset, to: now).map { date in
                let parts = calendar.dateComponents([.year, .month], from: date)
                return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
            }
        }
    }

    /// The bank keeps its books in India, whatever time zone the phone is in.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        return calendar
    }()
}

struct SavingsGoal: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable, Identifiable {
        case emergencyFund = "EMERGENCY_FUND", newCar = "NEW_CAR", vacation = "VACATION"
        case homePurchase = "HOME_PURCHASE", education = "EDUCATION", other = "OTHER"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .emergencyFund: "Emergency fund"
            case .newCar: "New car"
            case .vacation: "Vacation"
            case .homePurchase: "Home purchase"
            case .education: "Education"
            case .other: "Something else"
            }
        }
        var symbol: String {
            switch self {
            case .emergencyFund: "umbrella.fill"
            case .newCar: "car.fill"
            case .vacation: "airplane"
            case .homePurchase: "house.fill"
            case .education: "graduationcap.fill"
            case .other: "star.fill"
            }
        }
    }

    let id: String
    let name: String
    let kind: Kind
    let target: Money
    let saved: Money
    /// Calendar date, `2027-06-01`.
    let targetDate: String
    let suggestedMonthly: Money

    var isCompleted: Bool { saved >= target }
    var remaining: Money { max(.zero, target - saved) }
    /// Floored, so 99.9% never shows as 100%.
    var percentage: Int { target.minor > 0 ? Int(min(100, saved.minor * 100 / target.minor)) : 0 }
    var fraction: Double { Double(percentage) / 100 }
}

/// Same rule as the server: round up, so following the suggestion always reaches the target.
enum GoalCalculator {
    static func monthsRemaining(until target: Date, from now: Date, calendar: Calendar = MonthLabel.calendar) -> Int {
        let start = calendar.dateComponents([.year, .month, .day], from: now)
        let end = calendar.dateComponents([.year, .month, .day], from: target)
        let months = ((end.year ?? 0) - (start.year ?? 0)) * 12 + (end.month ?? 0) - (start.month ?? 0)
        return max(1, months + ((end.day ?? 0) >= (start.day ?? 0) ? 1 : 0))
    }

    static func monthlyContribution(target: Money, saved: Money, until date: Date, from now: Date = .now) -> Money {
        let remaining = target.minor - saved.minor
        guard remaining > 0 else { return .zero }
        let months = Int64(monthsRemaining(until: date, from: now))
        return Money(minor: (remaining + months - 1) / months)
    }
}

enum BillerCategory: String, CaseIterable, Sendable, Identifiable {
    case electricity = "ELECTRICITY", water = "WATER", mobile = "MOBILE", internet = "INTERNET", creditCard = "CREDIT_CARD", gas = "GAS"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .electricity: "Electricity"
        case .water: "Water"
        case .mobile: "Mobile recharge"
        case .internet: "Internet"
        case .creditCard: "Credit card"
        case .gas: "Gas"
        }
    }
    var symbol: String {
        switch self {
        case .electricity: "bolt.fill"
        case .water: "drop.fill"
        case .mobile: "iphone"
        case .internet: "wifi"
        case .creditCard: "creditcard.fill"
        case .gas: "flame.fill"
        }
    }
}

struct Biller: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let category: BillerCategory
}

struct SavedBiller: Identifiable, Hashable, Sendable {
    let id: String
    let nickname: String
    let consumerNumber: String
    let biller: Biller
    let dueDay: Int?
    let nextDueDate: String?
    let typicalAmount: Money?
}

struct BillPaymentRecord: Identifiable, Hashable, Sendable {
    let id: String
    let biller: Biller
    let consumerNumber: String
    let transaction: Transaction
}

struct Insight: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case summary = "SUMMARY", pattern = "PATTERN", budget = "BUDGET", savings = "SAVINGS", unusual = "UNUSUAL" }
    let id: Int
    let kind: Kind
    let title: String
    let detail: String
    let category: TransactionCategory?
}

struct InsightReport: Equatable, Sendable {
    let isAIGenerated: Bool
    let narrative: String?
    let insights: [Insight]
}
