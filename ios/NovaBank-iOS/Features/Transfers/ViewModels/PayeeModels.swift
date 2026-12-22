import Foundation
import Observation

@MainActor
@Observable
final class BeneficiariesModel {
    private(set) var state = Loadable<[Beneficiary]>.loading
    var accountNumber = ""
    var nickname = ""
    private(set) var isSaving = false
    var error: String?
    private let transfers: any TransferRepository

    init(transfers: any TransferRepository) { self.transfers = transfers }

    var canAdd: Bool { AccountNumber.isValid(accountNumber) && !isSaving }

    func load() async { state.finish(await capture { try await transfers.beneficiaries() }) }

    func add() async -> Bool {
        guard canAdd else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let name = nickname.trimmingCharacters(in: .whitespaces)
            _ = try await transfers.addBeneficiary(accountNumber: accountNumber, nickname: name.isEmpty ? nil : name)
            accountNumber = ""
            nickname = ""
            await load()
            return true
        } catch {
            self.error = error.userMessage
            return false
        }
    }

    func remove(_ beneficiary: Beneficiary) async {
        do {
            try await transfers.removeBeneficiary(id: beneficiary.id)
            state = .loaded((state.value ?? []).filter { $0.id != beneficiary.id })
        } catch {
            self.error = error.userMessage
        }
    }
}

@MainActor
@Observable
final class MoneyRequestsModel {
    private(set) var state = Loadable<[MoneyRequest]>.loading
    private(set) var accounts: [BankAccount] = []
    var payerNumber = ""
    var accountID: String?
    var amountText = ""
    var note = ""
    private(set) var isSending = false
    var error: String?
    private let dependencies: Dependencies

    init(dependencies: Dependencies) { self.dependencies = dependencies }

    var amount: Result<Money, AmountProblem> { AmountValidator.validate(amountText) }
    var canSend: Bool {
        if AccountNumber.isValid(payerNumber), accountID != nil, case .success = amount, !isSending { true } else { false }
    }

    func load() async {
        state.finish(await capture { try await dependencies.transfers.moneyRequests() })
        if accounts.isEmpty, let loaded = try? await dependencies.accounts.accounts() {
            accounts = loaded.filter { $0.status == .active }
            accountID = accountID ?? accounts.first?.id
        }
    }

    func send() async -> Bool {
        guard canSend, let accountID, case .success(let amount) = amount else { return false }
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            try await dependencies.transfers.requestMoney(from: payerNumber, into: accountID, amount: amount, note: note.isEmpty ? nil : note)
            (payerNumber, amountText, note) = ("", "", "")
            await load()
            return true
        } catch {
            self.error = error.userMessage
            return false
        }
    }

    func decline(_ request: MoneyRequest) async {
        do {
            try await dependencies.transfers.declineRequest(id: request.id)
            await load()
        } catch {
            self.error = error.userMessage
        }
    }
}
