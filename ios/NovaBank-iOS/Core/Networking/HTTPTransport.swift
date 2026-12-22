import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The seam between the app and the network. Tests and demo mode provide their own.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        // Account data must never land in a cache or cookie file on disk.
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppError.invalidResponse }
        return (data, http)
    }
}

struct RetryPolicy: Sendable {
    var maxAttempts = 3
    var baseDelay: Duration = .milliseconds(400)

    static let none = RetryPolicy(maxAttempts: 1)

    /// Exponential back-off with jitter, so many clients do not retry in step.
    func delay(afterAttempt attempt: Int) -> Duration {
        baseDelay * (1 << (attempt - 1)) * Double.random(in: 0.8...1.2)
    }

    func shouldRetry(_ error: AppError) -> Bool {
        switch error {
        case .timedOut, .connectionLost: true
        case .server(let status, _, _): [502, 503, 504].contains(status)
        default: false
        }
    }
}
