import Foundation

/// Derives a slow, salted hash. The app uses PBKDF2; tests use something fast.
protocol PINHasher: Sendable {
    func hash(pin: String, salt: Data) throws -> Data
}

enum PINCheck: Equatable, Sendable { case correct, wrong(attemptsLeft: Int), lockedOut }

/// Checks the app PIN on the device, so the app can be unlocked offline.
///
/// This only opens the local session. Payments always need the server to check the PIN again.
/// The attempt counter lives in the Keychain, so force-quitting the app does not reset it.
struct PINVerifier: Sendable {
    static let maxAttempts = 5
    let store: any SecureStore
    let hasher: any PINHasher

    private struct Record: Codable { let salt: Data; let hash: Data }

    var isSet: Bool { ((try? store.data(for: .pinVerifier)) ?? nil) != nil }

    func save(pin: String) throws {
        var generator = SystemRandomNumberGenerator()
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        let record = Record(salt: salt, hash: try hasher.hash(pin: pin, salt: salt))
        try store.set(JSONEncoder().encode(record), for: .pinVerifier)
        try store.remove(.pinAttempts)
    }

    func check(_ pin: String) throws -> PINCheck {
        guard let data = try store.data(for: .pinVerifier), let record = try? JSONDecoder().decode(Record.self, from: data) else { return .lockedOut }
        let failures = Int(try store.data(for: .pinAttempts)?.first ?? 0)
        guard failures < Self.maxAttempts else { return .lockedOut }
        // Count before checking: killing the app during the check cannot win a free guess.
        try store.set(Data([UInt8(failures + 1)]), for: .pinAttempts)
        guard Self.constantTimeEqual(try hasher.hash(pin: pin, salt: record.salt), record.hash) else {
            let left = Self.maxAttempts - failures - 1
            return left > 0 ? .wrong(attemptsLeft: left) : .lockedOut
        }
        try store.remove(.pinAttempts)
        return .correct
    }

    func erase() {
        try? store.remove(.pinVerifier)
        try? store.remove(.pinAttempts)
    }

    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
