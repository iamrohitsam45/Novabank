import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(NovaBankCore)
@testable import NovaBankCore
#else
@testable import NovaBank
#endif

@Suite struct RepositoryTests {
    @Test func fallsBackToALabelledCacheWhenOffline() async throws {
        let cache = InMemoryCacheStore()
        let live = try await signedInWorld(cache: cache).dependencies.accounts.dashboard()
        #expect(!live.isFromCache)
        let offline = try await signedInWorld(transport: StubTransport { _, _ in throw URLError(.notConnectedToInternet) }, cache: cache)
        let cached = try await offline.dependencies.accounts.dashboard()
        #expect(cached.isFromCache)
        #expect(cached.value == live.value)
    }

    @Test func doesNotHideServerErrorsBehindTheCache() async throws {
        let cache = InMemoryCacheStore()
        _ = try await signedInWorld(cache: cache).dependencies.accounts.dashboard()
        let failing = try await signedInWorld(transport: StubTransport { _, _ in (500, errorBody("INTERNAL_ERROR")) }, cache: cache)
        await #expect(throws: AppError.self) { try await failing.dependencies.accounts.dashboard() }
    }

    @Test func signOutErasesEverythingEvenIfTheServerIsUnreachable() async throws {
        let world = try await signedInWorld(transport: StubTransport { _, _ in throw URLError(.notConnectedToInternet) })
        await world.cache.save(Data("x".utf8), for: "dashboard")
        try world.dependencies.pinVerifier.save(pin: "246810")
        _ = world.deviceKey.createKey()
        await world.dependencies.auth.signOut()
        #expect(await world.session.current() == nil)
        #expect(await world.cache.load("dashboard") == nil)
        #expect(!world.dependencies.pinVerifier.isSet)
        #expect(!world.deviceKey.isEnrolled)
    }

    @Test func sendsMoneyAsAnInteger() async throws {
        let transport = StubTransport { _, _ in (422, errorBody("INSUFFICIENT_FUNDS")) }
        let world = try await signedInWorld(transport: transport)
        let draft = TransferDraft(sourceAccountID: "a", destination: .accountNumber("nova 1000000032"), amount: Money(userInput: "1234.56")!, remarks: "  ")
        _ = try? await world.dependencies.transfers.transfer(draft, confirmation: StepUpToken(value: "s"), key: IdempotencyKey())
        let body = String(decoding: try #require(await transport.requests.first?.httpBody), as: UTF8.self)
        #expect(body.contains(#""amountMinor":123456"#))
        #expect(body.contains("NOVA1000000032"))
        #expect(!body.contains("remarks"))
    }

    @Test func buildsTransactionQueries() {
        var filter = TransactionFilter(direction: .debit, category: .food, search: " chai ")
        filter.accountID = "a"
        let query = RemoteTransactionRepository.query(filter, cursor: "c")
        #expect(query == ["limit": "25", "cursor": "c", "accountId": "a", "direction": "DEBIT", "category": "FOOD", "search": "chai"])
        #expect(filter.activeCount == 2)
    }

    @Test func refusesUnknownStatusesButToleratesNewCategories() throws {
        func dto(status: String, category: String) -> TransactionDTO {
            TransactionDTO(id: "1", reference: "r", type: "TRANSFER", status: status, category: category, direction: "DEBIT", description: "d", amountMinor: 1, remarks: nil, counterpartyName: nil, failureCode: nil, settlesAt: nil, createdAt: .now)
        }
        #expect(try dto(status: "COMPLETED", category: "PETS").toDomain().category == .others)
        #expect(throws: AppError.invalidResponse) { try dto(status: "MAYBE", category: "FOOD").toDomain() }
    }

    @Test func clearsProfileFieldsWithNull() throws {
        let body = ProfileChangesBody(changes: ProfileChanges(phone: .some(nil), theme: .dark))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        #expect(json?.keys.sorted() == ["phone", "theme"])
        #expect(json?["phone"] is NSNull)
    }

    @Test func rejectsADocumentThatIsNotAPDF() {
        #expect(throws: AppError.invalidResponse) { try DocumentStore().write(Data("<html>".utf8), name: "x.pdf") }
    }
}

@Suite struct PINVerifierTests {
    @Test func locksAfterFiveWrongPINsAndSurvivesARestart() throws {
        let store = InMemorySecureStore()
        try PINVerifier(store: store, hasher: TestHasher()).save(pin: "246810")
        for left in [4, 3, 2, 1] { #expect(try PINVerifier(store: store, hasher: TestHasher()).check("000000") == .wrong(attemptsLeft: left)) }
        #expect(try PINVerifier(store: store, hasher: TestHasher()).check("000000") == .lockedOut)
        #expect(try PINVerifier(store: store, hasher: TestHasher()).check("246810") == .lockedOut)
    }
    @Test func aCorrectPINResetsTheCounterAndIsNotStored() throws {
        let store = InMemorySecureStore()
        let verifier = PINVerifier(store: store, hasher: TestHasher())
        try verifier.save(pin: "246810")
        _ = try verifier.check("000000")
        #expect(try verifier.check("246810") == .correct)
        #expect(try verifier.check("000000") == .wrong(attemptsLeft: 4))
        #expect(!String(decoding: store.data(for: .pinVerifier)!, as: UTF8.self).contains("246810"))
    }
}
