import Foundation

enum BiometryKind: Sendable {
    case none, touchID, faceID, opticID
    var title: String {
        switch self {
        case .none: "Biometrics"
        case .touchID: "Touch ID"
        case .faceID: "Face ID"
        case .opticID: "Optic ID"
        }
    }
    var symbol: String { self == .touchID ? "touchid" : self == .opticID ? "opticid" : "faceid" }
}

/// Unlocks the local session. Never used as proof towards the server.
protocol BiometricAuthenticating: Sendable {
    var kind: BiometryKind { get }
    func authenticate(reason: String) async throws
}

/// Signs server challenges with a key that only a successful biometric check can use.
protocol DeviceKeySigning: Sendable {
    var isEnrolled: Bool { get }
    /// Creates a new key and returns its public half (x963, base64).
    func createKey() throws -> String
    func sign(_ challenge: String, reason: String) async throws -> String
    func deleteKey()
}
