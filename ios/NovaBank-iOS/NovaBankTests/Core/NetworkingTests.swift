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

private struct Item: Codable, Sendable, Equatable { let value: Int }
private let endpoint = Endpoint<Item>(path: "/item")
private let ok = (200, #"{"value":1}"#)

@Suite struct APIClientTests {
    @Test func sendsHeadersQueryAndBody() async throws {
        let transport = StubTransport { _, _ in ok }
        let client = makeClient(transport, session: try await signedInSession())
        let key = IdempotencyKey()
        var request = Endpoint<Item>.money("/item", body: Item(value: 7), confirmation: StepUpToken(value: "step"), key: key)
        request.query = ["b": "2 & 3", "a": "1"]
        #expect(try await client.send(request) == Item(value: 1))
        let sent = try #require(await transport.requests.first)
        #expect(sent.url?.absoluteString == "https://api.test/api/v1/item?a=1&b=2%20%26%203")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer old")
        #expect(sent.value(forHTTPHeaderField: "Idempotency-Key") == key.value.uuidString.lowercased())
        #expect(sent.value(forHTTPHeaderField: "X-Step-Up-Token") == "step")
        #expect(try JSONDecoder().decode(Item.self, from: #require(sent.httpBody)) == Item(value: 7))
    }

    @Test func mapsServerAndTransportErrors() async throws {
        let session = try await signedInSession()
        let declined = makeClient(StubTransport { _, _ in (422, errorBody("INSUFFICIENT_FUNDS")) }, session: session)
        await #expect(throws: AppError.server(status: 422, code: "INSUFFICIENT_FUNDS", message: "Message for INSUFFICIENT_FUNDS")) { try await declined.send(endpoint) }
        let garbled = makeClient(StubTransport { _, _ in (200, "<html>") }, session: session)
        await #expect(throws: AppError.invalidResponse) { try await garbled.send(endpoint) }
        for (code, expected) in [(URLError.Code.notConnectedToInternet, AppError.offline), (.cannotConnectToHost, .serverUnreachable), (.timedOut, .timedOut), (.networkConnectionLost, .connectionLost)] {
            let client = makeClient(StubTransport { _, _ in throw URLError(code) }, session: session)
            await #expect(throws: expected) { try await client.send(endpoint) }
        }
    }

    @Test func retriesReadsButGivesUp() async throws {
        let session = try await signedInSession()
        let recovering = StubTransport { _, count in count < 3 ? (503, "") : ok }
        #expect(try await makeClient(recovering, session: session).send(endpoint).value == 1)
        #expect(await recovering.requests.count == 3)
        let broken = StubTransport { _, _ in (503, "") }
        await #expect(throws: AppError.self) { try await makeClient(broken, session: session).send(endpoint) }
        #expect(await broken.requests.count == 3)
    }

    @Test func neverRetriesAWriteWithoutAnIdempotencyKey() async throws {
        let transport = StubTransport { _, _ in throw URLError(.networkConnectionLost) }
        let client = makeClient(transport, session: try await signedInSession())
        await #expect(throws: AppError.connectionLost) { try await client.send(Endpoint<Item>(method: .post, path: "/item")) }
        #expect(await transport.requests.count == 1)
    }

    @Test func retriesAPaymentWithTheSameKey() async throws {
        let transport = StubTransport { _, count in if count == 1 { throw URLError(.networkConnectionLost) } else { ok } }
        let client = makeClient(transport, session: try await signedInSession())
        _ = try await client.send(Endpoint<Item>.money("/pay", body: Item(value: 1), confirmation: StepUpToken(value: "s"), key: IdempotencyKey()))
        let keys = await transport.requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        #expect(keys.count == 2)
        #expect(Set(keys).count == 1)
    }

    @Test func cancelsPromptly() async throws {
        let client = makeClient(StubTransport { _, _ in try await Task.sleep(for: .seconds(30)); return ok }, session: try await signedInSession())
        let task = Task { try await client.send(endpoint) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func readsBothDateFormats() {
        #expect(APIClient.parseDate("2026-12-22T18:04:59.555Z") != nil)
        #expect(APIClient.parseDate("2026-12-22T18:04:59Z") != nil)
        #expect(APIClient.parseDate("yesterday") == nil)
    }

    @Test func logsPathsWithoutIdentifiers() {
        #expect(SafeLogger.mask("/accounts/3fa85f64-5717-4562-b3fc-2c963f66afa6/balance") == "/accounts/:id/balance")
    }
}

@Suite struct TokenRefreshTests {
    /// 401 for the old token, success for the new one, and a slow refresh so requests pile up.
    private static func server(refreshStatus: Int = 200) -> StubTransport {
        StubTransport { request, _ in
            if request.url?.path.hasSuffix("/auth/refresh") == true {
                try await Task.sleep(for: .milliseconds(50))
                return refreshStatus == 200 ? (200, tokensBody("new")) : (refreshStatus, errorBody("INVALID_REFRESH_TOKEN"))
            }
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? ok : (401, errorBody("TOKEN_EXPIRED"))
        }
    }

    @Test func twentyParallelRequestsShareOneRefresh() async throws {
        let transport = Self.server()
        let session = try await signedInSession()
        let client = makeClient(transport, session: session)
        try await withThrowingTaskGroup(of: Item.self) { group in
            for _ in 0..<20 { group.addTask { try await client.send(endpoint) } }
            for try await item in group { #expect(item.value == 1) }
        }
        #expect(await transport.count("/auth/refresh") == 1)
        #expect(await session.current()?.accessToken == "new")
    }

    @Test func cancellingOneCallerDoesNotBreakTheOthers() async throws {
        let client = makeClient(Self.server(), session: try await signedInSession())
        let first = Task { try await client.send(endpoint) }
        try await Task.sleep(for: .milliseconds(15))
        let second = Task { try await client.send(endpoint) }
        try await Task.sleep(for: .milliseconds(5))
        first.cancel()
        #expect(try await second.value.value == 1)
    }

    @Test func aRejectedRefreshEndsTheSessionOnce() async throws {
        let session = try await signedInSession()
        let expirations = Counter()
        await session.setExpirationHandler { await expirations.increment() }
        let client = makeClient(Self.server(refreshStatus: 401), session: session)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { await #expect(throws: AppError.sessionExpired) { try await client.send(endpoint) } } }
        }
        #expect(await expirations.value == 1)
        #expect(await session.current() == nil)
    }

    @Test func aServerErrorDuringRefreshKeepsTheSession() async throws {
        let session = try await signedInSession()
        await #expect(throws: AppError.self) { try await makeClient(Self.server(refreshStatus: 500), session: session).send(endpoint) }
        #expect(await session.current()?.accessToken == "old")
    }

    @Test func signingOutDuringARefreshStaysSignedOut() async throws {
        let session = try await signedInSession()
        let task = Task { try await makeClient(Self.server(), session: session).send(endpoint) }
        try await Task.sleep(for: .milliseconds(20))
        await session.clear()
        _ = await task.result
        #expect(await session.current() == nil)
    }

    @Test func aRevokedSessionIsNotRefreshed() async throws {
        let transport = StubTransport { _, _ in (401, errorBody("SESSION_REVOKED")) }
        await #expect(throws: AppError.sessionExpired) { try await makeClient(transport, session: try await signedInSession()).send(endpoint) }
        #expect(await transport.count("/auth/refresh") == 0)
    }

    @Test func tokensSurviveARelaunchOnlyInTheSecureStore() async throws {
        let store = InMemorySecureStore()
        _ = try await signedInSession(store)
        #expect(await SessionStore(store: store).current()?.accessToken == "old")
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

@Suite struct RealtimeTests {
    @Test func parsesPackets() {
        #expect(SocketPacket(#"0{"sid":"x"}"#) == .opened)
        #expect(SocketPacket("2") == .ping)
        #expect(SocketPacket(#"40{"sid":"x"}"#) == .connected)
        #expect(SocketPacket(#"44{"message":"UNAUTHORIZED"}"#) == .refused)
        #expect(SocketPacket(#"42["transaction.updated",{"id":"1"}]"#) == .event(.transactionUpdated))
        #expect(SocketPacket("42[broken") == .other)
    }
}
