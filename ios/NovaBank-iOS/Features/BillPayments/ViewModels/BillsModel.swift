import Foundation
import Observation

@MainActor
@Observable
final class BillsModel {
    private(set) var saved = Loadable<[SavedBiller]>.loading
    private(set) var history = Loadable<[BillPaymentRecord]>.loading
    private(set) var accounts: [BankAccount] = []
    var error: String?
    private let dependencies: Dependencies
    private let revision: DataRevision

    init(dependencies: Dependencies, revision: DataRevision) {
        self.dependencies = dependencies
        self.revision = revision
    }

    /// Soonest first.
    var upcoming: [SavedBiller] {
        (saved.value ?? []).filter { $0.nextDueDate != nil }.sorted { ($0.nextDueDate ?? "") < ($1.nextDueDate ?? "") }
    }

    func load() async {
        saved.finish(await capture { try await dependencies.bills.savedBillers() })
        history.finish(await capture { try await dependencies.bills.history() })
        if let loaded = try? await dependencies.accounts.accounts() { accounts = loaded.filter { $0.status == .active } }
    }

    func remove(_ biller: SavedBiller) async {
        do {
            try await dependencies.bills.removeSavedBiller(id: biller.id)
            await load()
        } catch {
            self.error = error.userMessage
        }
    }

    func payFlow(_ bill: BillDraft) -> PaymentFlow<Transaction> {
        let bills = dependencies.bills
        return PaymentFlow(stepUp: dependencies.stepUp) { token, key in
            try await bills.pay(bill, confirmation: token, key: key)
        } onSuccess: { [revision] _ in revision.bump() }
    }
}

@MainActor
@Observable
final class PayBillModel {
    let category: BillerCategory
    let savedBiller: SavedBiller?
    private(set) var billers = Loadable<[Biller]>.loading
    var billerID: String?
    var consumerNumber = ""
    var amountText = ""
    var accountID: String?
    var shouldSave = false
    var nickname = ""
    var dueDay = 10
    private(set) var saveError: String?
    private let bills: any BillRepository

    init(category: BillerCategory, savedBiller: SavedBiller?, bills: any BillRepository) {
        self.category = category
        self.savedBiller = savedBiller
        self.bills = bills
        if let savedBiller {
            billerID = savedBiller.biller.id
            consumerNumber = savedBiller.consumerNumber
            amountText = savedBiller.typicalAmount?.editable ?? ""
        }
    }

    var biller: Biller? { savedBiller?.biller ?? billers.value?.first { $0.id == billerID } }
    var isConsumerNumberValid: Bool { consumerNumber.wholeMatch(of: /[A-Za-z0-9-]{4,24}/) != nil }

    func amount(available: Money?) -> Result<Money, AmountProblem> { AmountValidator.validate(amountText, available: available) }

    func load() async {
        billers.finish(await capture { try await bills.billers(category: category) })
        billerID = billerID ?? billers.value?.first?.id
    }

    func draft(available: Money?) -> BillDraft? {
        guard let billerID, let accountID, isConsumerNumberValid, case .success(let amount) = amount(available: available) else { return nil }
        return BillDraft(billerID: billerID, savedBillerID: savedBiller?.id, consumerNumber: consumerNumber, accountID: accountID, amount: amount)
    }

    /// Runs after a successful payment. A failure here never affects the payment.
    func saveBillerIfWanted() async {
        guard shouldSave, savedBiller == nil, let biller else { return }
        let name = nickname.trimmingCharacters(in: .whitespaces)
        guard case .success(let amount) = amount(available: nil) else { return }
        do {
            _ = try await bills.saveBiller(billerID: biller.id, consumerNumber: consumerNumber, nickname: name.isEmpty ? biller.name : name, dueDay: dueDay, typicalAmount: amount)
        } catch {
            saveError = "The bill was paid, but the biller could not be saved."
        }
    }
}
