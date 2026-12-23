import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct APIErrorBody: Decodable {
    struct Detail: Decodable { let code: String; let message: String }
    let error: Detail
}

struct TokensDTO: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    let sessionId: String
    var tokens: AuthTokens { AuthTokens(accessToken: accessToken, refreshToken: refreshToken, sessionID: sessionId) }
}

struct APIClient: Sendable {
    let baseURL: URL
    let transport: any HTTPTransport
    let session: SessionStore
    var retryPolicy = RetryPolicy()
    var logger = SafeLogger()

    func send<Response: Decodable>(_ endpoint: Endpoint<Response>) async throws -> Response {
        let data = try await data(for: endpoint)
        if Response.self == NoContent.self, let empty = NoContent() as? Response { return empty }
        do {
            return try Self.decoder.decode(Response.self, from: data)
        } catch {
            throw AppError.invalidResponse
        }
    }

    /// Raw bytes, for PDFs.
    func data<Response>(for endpoint: Endpoint<Response>) async throws -> Data {
        let token = endpoint.requiresAuth ? try await accessToken() : nil
        do {
            return try await sendWithRetry(endpoint, token: token)
        } catch AppError.server(401, let code, _) where endpoint.requiresAuth {
            guard code == "TOKEN_EXPIRED", let token else {
                await session.expire()
                throw AppError.sessionExpired
            }
            let fresh = try await session.refreshed(replacing: token) { refreshToken in
                let refresh = Endpoint<TokensDTO>(method: .post, path: "/auth/refresh", body: ["refreshToken": refreshToken], requiresAuth: false)
                return try await send(refresh).tokens
            }
            return try await sendWithRetry(endpoint, token: fresh)
        }
    }

    private func accessToken() async throws -> String {
        guard let tokens = await session.current() else { throw AppError.sessionExpired }
        return tokens.accessToken
    }

    private func sendWithRetry<Response>(_ endpoint: Endpoint<Response>, token: String?) async throws -> Data {
        var attempt = 1
        while true {
            do {
                return try await sendOnce(endpoint, token: token)
            } catch let error as AppError {
                guard endpoint.isSafeToRetry, attempt < retryPolicy.maxAttempts, retryPolicy.shouldRetry(error) else { throw error }
                try await Task.sleep(for: retryPolicy.delay(afterAttempt: attempt))
                attempt += 1
            }
        }
    }

    private func sendOnce<Response>(_ endpoint: Endpoint<Response>, token: String?) async throws -> Data {
        let request = try makeRequest(endpoint, token: token)
        let start = ContinuousClock.now
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            logger.log(method: endpoint.method.rawValue, path: endpoint.path, status: nil, duration: .now - start)
            throw Self.map(error)
        }
        logger.log(method: endpoint.method.rawValue, path: endpoint.path, status: response.statusCode, duration: .now - start)
        guard (200..<300).contains(response.statusCode) else {
            guard let body = try? Self.decoder.decode(APIErrorBody.self, from: data) else {
                throw AppError.server(status: response.statusCode, code: "HTTP_\(response.statusCode)", message: "NovaBank is not available right now. Please try again.")
            }
            throw AppError.server(status: response.statusCode, code: body.error.code, message: body.error.message)
        }
        return data
    }

    private func makeRequest<Response>(_ endpoint: Endpoint<Response>, token: String?) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: "api/v1" + endpoint.path), resolvingAgainstBaseURL: false)
        if !endpoint.query.isEmpty {
            components?.queryItems = endpoint.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components?.url else { throw AppError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = endpoint.body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let key = endpoint.idempotencyKey { request.setValue(key.value.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key") }
        for (name, value) in endpoint.headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    static func map(_ error: any Error) -> any Error {
        if error is AppError || error is CancellationError { return error }
        guard let urlError = error as? URLError else { return AppError.connectionLost }
        return switch urlError.code {
        case .cancelled: CancellationError()
        case .notConnectedToInternet, .dataNotAllowed: AppError.offline
        case .cannotFindHost, .cannotConnectToHost: AppError.serverUnreachable
        case .timedOut: AppError.timedOut
        default: AppError.connectionLost
        }
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date"))
            }
            return date
        }
        return decoder
    }()

    static func parseDate(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
