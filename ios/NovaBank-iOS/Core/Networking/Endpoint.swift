import Foundation

enum HTTPMethod: String, Sendable { case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE" }

/// A typed description of one API call. `Response` is what the call decodes to.
struct Endpoint<Response: Sendable>: Sendable {
    var method: HTTPMethod = .get
    var path: String
    var query: [String: String] = [:]
    var body: (any Encodable & Sendable)?
    var requiresAuth = true
    var headers: [String: String] = [:]
    var idempotencyKey: IdempotencyKey?

    /// GET can always be repeated. Anything else only with a key the server deduplicates on.
    var isSafeToRetry: Bool { method == .get || idempotencyKey != nil }
}

extension Endpoint {
    static func money(_ path: String, body: any Encodable & Sendable, confirmation: StepUpToken, key: IdempotencyKey) -> Endpoint {
        Endpoint(method: .post, path: path, body: body, headers: ["X-Step-Up-Token": confirmation.value], idempotencyKey: key)
    }
}

/// For endpoints that answer 204.
struct NoContent: Decodable, Sendable { }
