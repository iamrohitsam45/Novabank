import Foundation

/// Owns the tokens. Being an actor, it is also what makes refresh single-flight: however many
/// requests hit a 401 at once, exactly one refresh runs and everyone awaits its result.
///
/// This matters for more than speed. Refresh tokens are single use, and the server treats a
/// second use as theft and revokes the session.
actor SessionStore {
    private let store: any SecureStore
    private var tokens: AuthTokens?
    private var refreshTask: Task<AuthTokens, any Error>?
    private var onExpired: (@Sendable () async -> Void)?

    init(store: any SecureStore) {
        self.store = store
    }

    func setExpirationHandler(_ handler: @escaping @Sendable () async -> Void) { onExpired = handler }

    func current() -> AuthTokens? {
        if tokens == nil, let data = try? store.data(for: .session) {
            tokens = try? JSONDecoder().decode(AuthTokens.self, from: data)
        }
        return tokens
    }

    func save(_ new: AuthTokens) throws {
        try store.set(JSONEncoder().encode(new), for: .session)
        tokens = new
    }

    func clear() {
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        try? store.remove(.session)
    }

    /// Returns an access token newer than `staleToken`, refreshing only if nobody else already has.
    func refreshed(replacing staleToken: String, using refresh: @escaping @Sendable (String) async throws -> AuthTokens) async throws -> String {
        if let running = refreshTask { return try await running.value.accessToken }
        guard let current = current() else { throw AppError.sessionExpired }
        if current.accessToken != staleToken { return current.accessToken }

        // An unstructured task: cancelling the request that happened to start the refresh
        // must not cancel it for the others.
        let task = Task {
            do {
                return try await refresh(current.refreshToken)
            } catch AppError.server(401, _, _) {
                throw AppError.sessionExpired // For every waiting request, not just the first.
            }
        }
        refreshTask = task
        let result = await task.result
        // Signed out while refreshing: do not bring the session back to life.
        guard refreshTask == task else { throw AppError.sessionExpired }
        refreshTask = nil
        do {
            let new = try result.get()
            try save(new)
            return new.accessToken
        } catch AppError.sessionExpired {
            await expire()
            throw AppError.sessionExpired
        }
    }

    func expire() async {
        guard current() != nil else { return }
        clear()
        await onExpired?()
    }
}
