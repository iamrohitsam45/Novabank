import Foundation
import Observation

@MainActor
@Observable
final class AccountsModel {
    private(set) var state = Loadable<[BankAccount]>.loading
    var newKind = BankAccount.Kind.savings
    var newNickname = ""
    private(set) var isCreating = false
    private(set) var createError: String?

    private let accounts: any AccountRepository
    private let revision: DataRevision

    init(accounts: any AccountRepository, revision: DataRevision) {
        self.accounts = accounts
        self.revision = revision
    }

    var canCreate: Bool { !newNickname.trimmingCharacters(in: .whitespaces).isEmpty && !isCreating }

    func load() async { state.finish(await capture { try await accounts.accounts() }) }

    func create() async -> Bool {
        guard canCreate else { return false }
        isCreating = true
        createError = nil
        defer { isCreating = false }
        do {
            _ = try await accounts.openAccount(kind: newKind, nickname: newNickname.trimmingCharacters(in: .whitespaces))
            newNickname = ""
            revision.bump()
            await load()
            return true
        } catch {
            createError = error.userMessage
            return false
        }
    }
}

@MainActor
@Observable
final class AccountDetailModel {
    private(set) var state: Loadable<BankAccount>
    private(set) var isBusy = false
    var error: String?
    var document: URL?

    private let id: String
    private let accounts: any AccountRepository
    private let revision: DataRevision

    init(id: String, accounts: any AccountRepository, revision: DataRevision) {
        self.id = id
        state = .loading
        self.accounts = accounts
        self.revision = revision
    }

    func load() async { state.finish(await capture { try await accounts.account(id: id) }) }

    func toggleFrozen() async {
        guard let account = state.value else { return }
        await change { try await self.accounts.setStatus(id: self.id, status: account.status == .active ? .frozen : .active) }
    }
    func close() async -> Bool { await change { try await self.accounts.setStatus(id: self.id, status: .closed) } }
    func rename(_ nickname: String) async { await change { try await self.accounts.rename(id: self.id, nickname: nickname) } }
    func setDailyLimit(_ limit: Money) async { await change { try await self.accounts.setDailyLimit(id: self.id, limit: limit) } }

    func openStatement(month: String) async {
        isBusy = true
        defer { isBusy = false }
        do { document = try await accounts.statementPDF(id: id, month: month) } catch { if !error.isCancellation { self.error = error.userMessage } }
    }

    @discardableResult
    private func change(_ work: () async throws -> BankAccount) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            state = .loaded(try await work())
            revision.bump()
            return true
        } catch {
            self.error = error.userMessage
            return false
        }
    }
}
