import Foundation

enum AppError: Error, Equatable, Sendable {
    case offline
    /// The device may be online, but nothing answered at the server's address. The request was not sent.
    case serverUnreachable
    case timedOut
    /// The request may have reached the server, but no answer came back.
    case connectionLost
    case sessionExpired
    case server(status: Int, code: String, message: String)
    case invalidResponse
    case biometricsUnavailable
    case biometricsCancelled
    case storage

    var message: String {
        switch self {
        case .offline: "You are offline. Connect to the internet and try again."
        case .serverUnreachable: "Cannot reach the NovaBank server. Check that it is running, then try again."
        case .timedOut: "This is taking too long. Please try again."
        case .connectionLost: "The connection dropped. Please try again."
        case .sessionExpired: "Your session has ended. Please sign in again."
        case .server(_, _, let message): message
        case .invalidResponse: "NovaBank sent an answer this app could not read."
        case .biometricsUnavailable: "Biometrics are not available. Use your PIN."
        case .biometricsCancelled: "Biometric confirmation was cancelled."
        case .storage: "The app could not save securely on this device."
        }
    }

    var code: String? {
        if case .server(_, let code, _) = self { code } else { nil }
    }

    /// True when we cannot know whether the server acted. Only such failures keep the same
    /// idempotency key, so a retry is recognised as the same payment.
    var isOutcomeUnknown: Bool {
        switch self {
        case .timedOut, .connectionLost, .invalidResponse: true
        case .server(let status, _, _): status >= 500
        default: false
        }
    }
}

extension Error {
    /// A sentence that is safe to show to a person.
    var userMessage: String { (self as? AppError)?.message ?? "Something went wrong. Please try again." }
    var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}
