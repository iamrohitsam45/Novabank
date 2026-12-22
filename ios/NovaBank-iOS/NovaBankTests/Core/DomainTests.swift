import Foundation
import Testing
#if canImport(NovaBankCore)
@testable import NovaBankCore
#else
@testable import NovaBank
#endif

@Suite struct MoneyTests {
    @Test(arguments: [(0, "₹0.00"), (5, "₹0.05"), (99_999, "₹999.99"), (100_000, "₹1,000.00"), (12_345_678, "₹1,23,456.78"), (100_000_000_00, "₹10,00,00,000.00"), (-250_050, "-₹2,500.50")])
    func formats(minor: Int, text: String) { #expect(Money(minor: Int64(minor)).formatted == text) }

    @Test(arguments: [("1500", 150_000), ("1,500.5", 150_050), ("₹ 99.99", 9_999), (".5", 50), ("7.", 700), ("0", 0)])
    func parses(text: String, minor: Int) { #expect(Money(userInput: text)?.minor == Int64(minor)) }

    @Test(arguments: ["", ".", "abc", "1.234", "1.2.3", "-5", "1e5", "٣", "1234567890123"])
    func rejects(text: String) { #expect(Money(userInput: text) == nil) }

    @Test func roundTripsThroughTheEditField() {
        for minor in [1, 50, 100, 12_345, 150_050] as [Int64] { #expect(Money(userInput: Money(minor: minor).editable)?.minor == minor) }
    }

    /// 0.1 + 0.2 is the classic floating-point failure. Paise are exact.
    @Test func addsExactly() { #expect((Money(userInput: "0.1")! + Money(userInput: "0.2")!) == Money(userInput: "0.3")!) }
    @Test func speaksNaturally() { #expect(Money(minor: 150_050).spoken == "1500 rupees and 50 paise") }
}

@Suite struct ValidationTests {
    @Test func checksAmountsInOrder() {
        let available = Money(minor: 100_00)
        #expect(AmountValidator.validate(" ") == .failure(.missing))
        #expect(AmountValidator.validate("ten") == .failure(.unreadable))
        #expect(AmountValidator.validate("0") == .failure(.zero))
        #expect(AmountValidator.validate("10000000.01") == .failure(.tooLarge))
        #expect(AmountValidator.validate("100.01", available: available) == .failure(.insufficientFunds(available: available)))
        #expect(AmountValidator.validate("50", available: available, dailyLimit: Money(minor: 40_00)) == .failure(.overDailyLimit(limit: Money(minor: 40_00))))
        #expect(AmountValidator.validate("100", available: available) == .success(available))
    }

    /// These numbers come from the backend's seed, so both Luhn implementations must agree.
    @Test(arguments: ["NOVA1000000016", "nova 1000 0000 24", "NOVA1000000032"])
    func acceptsBackendAccountNumbers(number: String) { #expect(AccountNumber.isValid(number)) }

    @Test func catchesEverySingleDigitTypo() {
        let digits = Array("1000000016")
        for index in digits.indices {
            var typo = digits
            typo[index] = Character("\((digits[index].wholeNumberValue! + 1) % 10)")
            #expect(!AccountNumber.isValid("NOVA" + String(typo)))
        }
        #expect(!AccountNumber.isValid("NOVA100000001"))
        #expect(!AccountNumber.isValid("BANK1000000016"))
    }

    @Test(arguments: [("a@b.co", true), (" a@b.co ", true), ("a@b", false), ("a b@c.com", false), ("", false)])
    func checksEmails(text: String, valid: Bool) { #expect(CredentialRules.isEmail(text) == valid) }

    @Test func checksPasswordsAndPINs() {
        #expect(CredentialRules.passwordProblem("short1") != nil)
        #expect(CredentialRules.passwordProblem("onlyletters") != nil)
        #expect(CredentialRules.passwordProblem("DemoPass2026") == nil)
        for weak in ["111111", "123456", "987654", "12345", "12345a"] { #expect(CredentialRules.pinProblem(weak) != nil) }
        #expect(CredentialRules.pinProblem("246810") == nil)
    }
}

@Suite struct GoalTests {
    private func date(_ text: String) -> Date { APIClient.parseDate(text + "T06:00:00Z")! }

    @Test func roundsUpSoTheTargetIsReached() {
        let monthly = GoalCalculator.monthlyContribution(target: Money(minor: 10_000), saved: .zero, until: date("2027-02-20"), from: date("2026-12-15"))
        #expect(monthly.minor == 3_334)
        #expect(monthly.minor * 3 >= 10_000)
    }
    @Test func handlesReachedAndPastGoals() {
        #expect(GoalCalculator.monthlyContribution(target: Money(minor: 100), saved: Money(minor: 150), until: .now) == .zero)
        #expect(GoalCalculator.monthsRemaining(until: date("2026-01-01"), from: date("2026-12-15")) == 1)
    }
    @Test func neverRoundsProgressUpToComplete() {
        let goal = SavingsGoal(id: "1", name: "Car", kind: .newCar, target: Money(minor: 100_000), saved: Money(minor: 99_999), targetDate: "2027-01-01", suggestedMonthly: .zero)
        #expect(goal.percentage == 99)
        #expect(!goal.isCompleted)
    }
    @Test func listsMonthsInTheBankTimeZone() {
        #expect(MonthLabel.recent(3, now: APIClient.parseDate("2026-12-31T19:00:00Z")!) == ["2027-01", "2026-12", "2026-11"])
    }
}

@Suite struct DeepLinkTests {
    private let id = "3fa85f64-5717-4562-b3fc-2c963f66afa6"
    private func open(_ text: String) -> Destination? { URL(string: text).flatMap(DeepLink.destination) }

    @Test func opensKnownPlaces() {
        #expect(open("novabank://send") == .sendMoney)
        #expect(open("novabank://transactions/\(id)") == .transaction(id: id))
        #expect(open("https://novabank-api.onrender.com/app/goals") == .goals)
    }
    @Test(arguments: [
        "novabank://nowhere", "novabank://transactions/../../profile", "novabank://transactions/123", "novabank://send/extra", "https://evil.example/app/goals",
        "https://novabank-api.onrender.com/goals", "http://novabank-api.onrender.com/app/goals", "javascript:alert(1)",
    ])
    func refusesEverythingElse(link: String) { #expect(open(link) == nil) }
}
