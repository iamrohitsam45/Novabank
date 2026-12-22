import Foundation

struct TransferDraft: Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        case ownAccount(id: String)
        case beneficiary(id: String)
        case accountNumber(String)
    }
    var sourceAccountID: String
    var destination: Destination
    var amount: Money
    var remarks: String?
    var moneyRequestID: String?
}

enum AmountProblem: Error, Equatable, Sendable {
    case missing, unreadable, zero, tooLarge, insufficientFunds(available: Money), overDailyLimit(limit: Money)

    var message: String {
        switch self {
        case .missing: "Enter an amount."
        case .unreadable: "Enter an amount like 1500 or 1500.50."
        case .zero: "The amount must be more than zero."
        case .tooLarge: "The most you can send at once is \(Money.maximum.formatted)."
        case .insufficientFunds(let available): "You have \(available.formatted) available."
        case .overDailyLimit(let limit): "This is over the daily limit of \(limit.formatted)."
        }
    }
}

/// Early feedback only. The server repeats every one of these checks under a lock.
enum AmountValidator {
    static func validate(_ text: String, available: Money? = nil, dailyLimit: Money? = nil) -> Result<Money, AmountProblem> {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .failure(.missing) }
        guard let amount = Money(userInput: text) else { return .failure(.unreadable) }
        guard amount > .zero else { return .failure(.zero) }
        guard amount <= .maximum else { return .failure(.tooLarge) }
        if let available, amount > available { return .failure(.insufficientFunds(available: available)) }
        if let dailyLimit, amount > dailyLimit { return .failure(.overDailyLimit(limit: dailyLimit)) }
        return .success(amount)
    }
}

enum AccountNumber {
    static func normalise(_ text: String) -> String { text.uppercased().filter { !$0.isWhitespace && $0 != "-" } }

    /// `NOVA` + 9 digits + Luhn check digit. Catches typos without a network call.
    static func isValid(_ text: String) -> Bool {
        let value = normalise(text)
        let digits = value.dropFirst(4).compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        guard value.hasPrefix("NOVA"), value.count == 14, digits.count == 10 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, item in
            let (index, digit) = item
            guard index % 2 == 1 else { return total + digit }
            return total + (digit * 2 > 9 ? digit * 2 - 9 : digit * 2)
        }
        return sum % 10 == 0
    }
}

enum CredentialRules {
    static func isEmail(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s.]{2,}/) != nil
    }

    static func passwordProblem(_ text: String) -> String? {
        if text.count < 10 { return "Use at least 10 characters." }
        if !text.contains(where: \.isLetter) { return "Add at least one letter." }
        if !text.contains(where: \.isNumber) { return "Add at least one number." }
        return nil
    }

    static func pinProblem(_ pin: String) -> String? {
        guard pin.count == 6, pin.allSatisfy({ $0.isASCII && $0.isNumber }) else { return "Use exactly 6 digits." }
        if Set(pin).count == 1 || "01234567890".contains(pin) || "09876543210".contains(pin) { return "Choose a PIN that is harder to guess." }
        return nil
    }
}
