import Foundation

// DTO -> entity. An unknown category or biller type degrades to a safe default, so a newer
// server does not break an older app. An unknown status or direction is an error instead:
// guessing whether money arrived would be worse than showing a message.

private func required<Value: RawRepresentable>(_ raw: Value.RawValue) throws -> Value {
    guard let value = Value(rawValue: raw) else { throw AppError.invalidResponse }
    return value
}

extension AccountDTO {
    func toDomain() throws -> BankAccount {
        BankAccount(
            id: id, kind: try required(type), nickname: nickname, accountNumber: accountNumber, status: try required(status),
            available: Money(minor: availableMinor), ledger: Money(minor: ledgerMinor), dailyTransferLimit: Money(minor: dailyTransferLimitMinor), createdAt: createdAt
        )
    }
}

extension TransactionDTO {
    func toDomain() throws -> Transaction {
        Transaction(
            id: id, reference: reference, kind: try required(type), status: try required(status), category: TransactionCategory(rawValue: category) ?? .others,
            direction: try required(direction), amount: Money(minor: amountMinor), title: description, remarks: remarks, counterparty: counterpartyName,
            failureCode: failureCode, settlesAt: settlesAt, createdAt: createdAt
        )
    }
}

extension CardDTO {
    func toDomain() -> VirtualCard {
        VirtualCard(
            id: id, accountID: accountId, maskedNumber: maskedNumber, cardholder: cardholderName,
            expiry: String(format: "%02d/%02d", expiryMonth, expiryYear % 100), isFrozen: status != "ACTIVE",
            perTransactionLimit: Money(minor: perTransactionLimitMinor), monthlyLimit: Money(minor: monthlyLimitMinor),
            onlineEnabled: onlineEnabled, internationalEnabled: internationalEnabled
        )
    }
}

extension CategoryDTO {
    func toDomain() -> CategorySpending {
        CategorySpending(category: TransactionCategory(rawValue: category) ?? .others, amount: Money(minor: amountMinor), previous: Money(minor: previousMinor), count: transactionCount, percentage: percentage)
    }
}

extension DashboardDTO {
    func toDomain() throws -> Dashboard {
        Dashboard(
            fullName: fullName, totalAvailable: Money(minor: totalAvailableMinor), savings: Money(minor: savingsMinor), current: Money(minor: currentMinor),
            accounts: try accounts.map { try $0.toDomain() }, card: card?.toDomain(), recentTransactions: try recentTransactions.map { try $0.toDomain() },
            income: Money(minor: incomeMinor), expenses: Money(minor: expensesMinor), topCategories: topCategories.map { $0.toDomain() }, unreadCount: unreadCount
        )
    }
}

extension OverviewDTO {
    func toDomain() -> SpendingOverview {
        SpendingOverview(
            month: month, income: Money(minor: incomeMinor), expenses: Money(minor: expensesMinor), previousExpenses: Money(minor: previousExpensesMinor),
            savingsPercentage: savingsPercentage, highestCategory: highestCategory.flatMap(TransactionCategory.init), categories: categories.map { $0.toDomain() },
            weekly: weekly.map { WeeklySpending(week: $0.week, amount: Money(minor: $0.amountMinor)) },
            budgets: budgets.compactMap { budget in
                TransactionCategory(rawValue: budget.category).map {
                    BudgetProgress(category: $0, limit: Money(minor: budget.limitMinor), spent: Money(minor: budget.spentMinor), percentage: budget.percentage)
                }
            }
        )
    }
}

extension GoalDTO {
    func toDomain() -> SavingsGoal {
        SavingsGoal(
            id: id, name: name, kind: SavingsGoal.Kind(rawValue: kind) ?? .other, target: Money(minor: targetMinor), saved: Money(minor: savedMinor),
            targetDate: targetDate, suggestedMonthly: Money(minor: suggestedMonthlyMinor)
        )
    }
}

extension BillerDTO {
    func toDomain() -> Biller { Biller(id: id, name: name, category: BillerCategory(rawValue: category) ?? .electricity) }
}
extension SavedBillerDTO {
    func toDomain() -> SavedBiller {
        SavedBiller(id: id, nickname: nickname, consumerNumber: consumerNumber, biller: biller.toDomain(), dueDay: dueDay, nextDueDate: nextDueDate, typicalAmount: typicalAmountMinor.map(Money.init))
    }
}
extension BillPaymentDTO {
    func toDomain() throws -> BillPaymentRecord {
        BillPaymentRecord(id: id, biller: biller.toDomain(), consumerNumber: consumerNumber, transaction: try transaction.toDomain())
    }
}

extension InsightsDTO {
    func toDomain() -> InsightReport {
        InsightReport(isAIGenerated: source == "AI", narrative: narrative, insights: insights.enumerated().map { index, item in
            Insight(id: index, kind: Insight.Kind(rawValue: item.kind) ?? .summary, title: item.title, detail: item.detail, category: item.category.flatMap(TransactionCategory.init))
        })
    }
}

extension BeneficiaryDTO {
    func toDomain() -> Beneficiary { Beneficiary(id: id, name: name, nickname: nickname, accountNumber: accountNumber) }
}
extension MoneyRequestDTO {
    func toDomain() throws -> MoneyRequest {
        MoneyRequest(id: id, isIncoming: direction == "INCOMING", status: try required(status), amount: Money(minor: amountMinor), note: note, counterparty: counterpartyName, accountNumber: accountNumber, createdAt: createdAt)
    }
}

extension NotificationDTO {
    func toDomain() -> AppNotification {
        AppNotification(id: id, kind: type, title: title, body: body, link: link.flatMap(URL.init(string:)), isRead: isRead, createdAt: createdAt)
    }
}

extension ProfileDTO {
    func toDomain() -> UserProfile {
        UserProfile(
            id: id, email: email, fullName: fullName, phone: phone, city: city, hasPIN: hasPin, theme: .init(rawValue: theme) ?? .system,
            language: .init(rawValue: language) ?? .english, loginAlerts: loginAlerts, transactionAlerts: transactionAlerts, reminderAlerts: reminderAlerts,
            hideBalances: hideBalances, aiInsightsEnabled: aiInsightsEnabled
        )
    }
}

extension ChallengeDTO {
    func toDomain() -> OTPChallenge { OTPChallenge(id: challengeId, expiresAt: expiresAt, demoCode: demoCode) }
}
extension UserDTO {
    func toDomain() -> SessionUser { SessionUser(id: id, email: email, fullName: fullName, hasPIN: hasPin) }
}

extension TransferDraft {
    var body: TransferBody {
        let target: TransferBody.Destination = switch destination {
        case .ownAccount(let id): .init(kind: "OWN_ACCOUNT", accountId: id)
        case .beneficiary(let id): .init(kind: "BENEFICIARY", beneficiaryId: id)
        case .accountNumber(let number): .init(kind: "ACCOUNT_NUMBER", accountNumber: AccountNumber.normalise(number))
        }
        let note = remarks?.trimmingCharacters(in: .whitespacesAndNewlines)
        return TransferBody(sourceAccountId: sourceAccountID, destination: target, amountMinor: amount.minor, remarks: note?.isEmpty == false ? note : nil, moneyRequestId: moneyRequestID)
    }
}
