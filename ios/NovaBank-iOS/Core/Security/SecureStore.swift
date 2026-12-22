import Foundation

enum SecureKey: String, CaseIterable, Sendable {
    case session, pinVerifier, pinAttempts, deviceID, cacheKey, deviceKey
}

/// Small secrets. The app uses the Keychain; tests use memory. UserDefaults is never an option.
protocol SecureStore: Sendable {
    func data(for key: SecureKey) throws -> Data?
    func set(_ data: Data, for key: SecureKey) throws
    func remove(_ key: SecureKey) throws
}

final class InMemorySecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [SecureKey: Data] = [:]
    func data(for key: SecureKey) -> Data? { lock.withLock { values[key] } }
    func set(_ data: Data, for key: SecureKey) { lock.withLock { values[key] = data } }
    func remove(_ key: SecureKey) { lock.withLock { values[key] = nil } }
}
