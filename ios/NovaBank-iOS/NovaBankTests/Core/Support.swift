import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(NovaBankCore)
@testable import NovaBankCore
#else
@testable import NovaBank
#endif

let testURL = URL(string: "https://api.test")!

/// Fast stand-in for PBKDF2. Not secure, and only compiled into tests.
struct TestHasher: PINHasher {
    func hash(pin: String, salt: Data) -> Data { salt + Data(pin.utf8.reversed()) }
}

struct TestBiometrics: BiometricAuthenticating {
    var kind = BiometryKind.faceID
    var error: AppError?
    func authenticate(reason: String) async throws { if let error { throw error } }
}

final class TestDeviceKey: DeviceKeySigning, @unchecked Sendable {
    private let lock = NSLock()
    private var enrolled = false
    var isEnrolled: Bool { lock.withLock { enrolled } }
    func createKey() -> String { lock.withLock { enrolled = true }; return "public-key" }
    func sign(_ challenge: String, reason: String) async throws -> String { "signed:\(challenge)" }
    func deleteKey() { lock.withLock { enrolled = false } }
}

/// Scripted transport that records every request.
actor StubTransport: HTTPTransport {
    typealias Handler = @Sendable (URLRequest, _ count: Int) async throws -> (Int, String)
    private let handler: Handler
    private(set) var requests: [URLRequest] = []
    init(_ handler: @escaping Handler) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body) = try await handler(request, requests.count)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    func count(_ path: String) -> Int { requests.filter { $0.url?.path == "/api/v1" + path }.count }
}

func errorBody(_ code: String) -> String { #"{"error":{"code":"\#(code)","message":"Message for \#(code)","requestId":"r"}}"# }
func tokensBody(_ access: String) -> String { #"{"accessToken":"\#(access)","refreshToken":"refresh-\#(access)","sessionId":"s"}"# }

func signedInSession(_ store: InMemorySecureStore = InMemorySecureStore(), access: String = "old") async throws -> SessionStore {
    let session = SessionStore(store: store)
    try await session.save(AuthTokens(accessToken: access, refreshToken: "refresh-\(access)", sessionID: "s"))
    return session
}

func makeClient(_ transport: any HTTPTransport, session: SessionStore) -> APIClient {
    APIClient(baseURL: testURL, transport: transport, session: session, retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(1)))
}

struct TestWorld {
    let dependencies: Dependencies
    let secureStore: InMemorySecureStore
    let session: SessionStore
    let cache: InMemoryCacheStore
    let deviceKey: TestDeviceKey
}

/// Real repositories over any transport. The default is the in-app demo server.
func makeWorld(
    transport: any HTTPTransport = DemoServer(), baseURL: URL = testURL, biometrics: TestBiometrics = TestBiometrics(), cache: InMemoryCacheStore = InMemoryCacheStore()
) -> TestWorld {
    let store = InMemorySecureStore(), key = TestDeviceKey()
    let session = SessionStore(store: store)
    let dependencies = Dependencies.live(
        baseURL: baseURL, transport: transport, secureStore: store, cache: cache, session: session, deviceName: "Test iPhone", hasher: TestHasher(),
        biometrics: biometrics, deviceKey: key, retryPolicy: RetryPolicy(maxAttempts: 2, baseDelay: .milliseconds(1))
    )
    return TestWorld(dependencies: dependencies, secureStore: store, session: session, cache: cache, deviceKey: key)
}

func signedInWorld(transport: any HTTPTransport = DemoServer(), biometrics: TestBiometrics = TestBiometrics(), cache: InMemoryCacheStore = InMemoryCacheStore()) async throws -> TestWorld {
    let world = makeWorld(transport: transport, biometrics: biometrics, cache: cache)
    try await world.session.save(AuthTokens(accessToken: "demo-access", refreshToken: "demo-refresh", sessionID: "s"))
    return world
}
