import Foundation
import Observation

/// Shows a held transfer on the Lock Screen. ActivityKit in the app, a spy in tests.
@MainActor
protocol TransferActivityTracking {
    func start(for transaction: Transaction)
    func update(_ transaction: Transaction)
}

/// Fills the send form from a deep link or a money request.
struct TransferPrefill: Hashable, Sendable {
    var accountNumber: String?
    var recipientName: String?
    var amount: Money?
    var note: String?
    var moneyRequestID: String?
}

@MainActor
@Observable
final class SendMoneyModel {
    enum Mode: String, CaseIterable, Identifiable {
        case beneficiary, accountNumber, ownAccount
        var id: Self { self }
    }

    var mode = Mode.beneficiary
    var sourceID: String?
    var beneficiaryID: String?
    var ownAccountID: String?
    var accountNumber = "" { didSet { if accountNumber != oldValue { holder = nil; lookupError = nil } } }
    var amountText = ""
    var remarks = ""

    private(set) var accounts: [BankAccount] = []
    private(set) var beneficiaries: [Beneficiary] = []
    private(set) var holder: AccountHolder?
    private(set) var isLookingUp = false
    private(set) var lookupError: String?
    private(set) var loadError: String?
    private(set) var isLoading = true
    /// Set once the form is confirmed; owns submission and its idempotency key.
    var payment: PaymentFlow<Transaction>?

    let prefill: TransferPrefill?
    private let dependencies: Dependencies
    private let revision: DataRevision
    private let activity: (any TransferActivityTracking)?

    init(dependencies: Dependencies, revision: DataRevision, activity: (any TransferActivityTracking)? = nil, prefill: TransferPrefill? = nil) {
        self.dependencies = dependencies
        self.revision = revision
        self.activity = activity
        self.prefill = prefill
        if let prefill {
            if let number = prefill.accountNumber {
                mode = .accountNumber
                accountNumber = number
            }
            amountText = prefill.amount?.editable ?? ""
            remarks = prefill.note ?? ""
        }
    }

    var source: BankAccount? { accounts.first { $0.id == sourceID } }
    /// A money request fixes who is paid and how much.
    var isLocked: Bool { prefill?.moneyRequestID != nil }

    func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            async let accounts = dependencies.accounts.accounts()
            async let beneficiaries = dependencies.transfers.beneficiaries()
            self.accounts = try await accounts.filter { $0.status == .active }
            self.beneficiaries = try await beneficiaries
            if source == nil { sourceID = self.accounts.max { $0.available < $1.available }?.id }
            if self.beneficiaries.isEmpty, mode == .beneficiary { mode = .accountNumber }
        } catch {
            if !error.isCancellation { loadError = error.userMessage }
        }
        if mode == .accountNumber, !accountNumber.isEmpty { await lookUp() }
    }

    func lookUp() async {
        guard holder == nil, !isLookingUp else { return }
        guard AccountNumber.isValid(accountNumber) else {
            lookupError = "Check the account number. It starts with NOVA and has 10 digits."
            return
        }
        isLookingUp = true
        lookupError = nil
        defer { isLookingUp = false }
        let number = accountNumber
        do {
            let found = try await dependencies.transfers.lookUp(accountNumber: number)
            // Ignore an answer for a number that was edited in the meantime.
            if number == accountNumber { holder = found }
        } catch {
            if number == accountNumber, !error.isCancellation { lookupError = error.userMessage }
        }
    }

    var amount: Result<Money, AmountProblem> {
        AmountValidator.validate(amountText, available: source?.available, dailyLimit: mode == .ownAccount ? nil : source?.dailyTransferLimit)
    }

    /// Shown under the field once something was typed.
    var amountError: String? {
        if !amountText.isEmpty, case .failure(let problem) = amount { problem.message } else { nil }
    }

    var recipientName: String? {
        switch mode {
        case .beneficiary: beneficiaries.first { $0.id == beneficiaryID }?.name
        case .accountNumber: holder?.maskedName
        case .ownAccount: accounts.first { $0.id == ownAccountID && $0.id != sourceID }?.nickname
        }
    }

    var draft: TransferDraft? {
        guard let source, recipientName != nil, case .success(let amount) = amount, remarks.count <= 140 else { return nil }
        let destination: TransferDraft.Destination
        switch mode {
        case .beneficiary:
            guard let beneficiaryID else { return nil }
            destination = .beneficiary(id: beneficiaryID)
        case .accountNumber: destination = .accountNumber(accountNumber)
        case .ownAccount:
            guard let ownAccountID else { return nil }
            destination = .ownAccount(id: ownAccountID)
        }
        return TransferDraft(sourceAccountID: source.id, destination: destination, amount: amount, remarks: remarks, moneyRequestID: prefill?.moneyRequestID)
    }

    /// Freezes the draft. What the person confirms is exactly what is sent.
    func review() {
        guard let draft else { return }
        let transfers = dependencies.transfers
        payment = PaymentFlow(stepUp: dependencies.stepUp) { token, key in
            try await transfers.transfer(draft, confirmation: token, key: key)
        } onSuccess: { [revision, activity] transaction in
            revision.bump()
            if transaction.status == .pending { activity?.start(for: transaction) }
        }
    }
}

/// Follows a held transfer until it settles.
@MainActor
@Observable
final class TransferStatusModel {
    private(set) var transaction: Transaction
    private let transfers: any TransferRepository
    private let revision: DataRevision
    private let activity: (any TransferActivityTracking)?
    private let interval: Duration

    init(transaction: Transaction, transfers: any TransferRepository, revision: DataRevision, activity: (any TransferActivityTracking)?, interval: Duration = .seconds(5)) {
        self.transaction = transaction
        self.transfers = transfers
        self.revision = revision
        self.activity = activity
        self.interval = interval
    }

    /// Ends when the transfer is final or the view goes away. Network errors just wait for the next turn.
    func follow() async {
        while transaction.status == .pending, !Task.isCancelled {
            guard (try? await Task.sleep(for: interval)) != nil else { return }
            guard let latest = try? await transfers.status(id: transaction.id), latest.status != .pending else { continue }
            transaction = latest
            activity?.update(latest)
            revision.bump()
        }
    }
}
