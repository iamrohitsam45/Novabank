import Foundation
import Observation

@MainActor
@Observable
final class DashboardModel {
    private(set) var state = Loadable<Synced<Dashboard>>.loading
    /// Set when a refresh fails while older content stays visible.
    private(set) var refreshError: String?
    private let accounts: any AccountRepository
    private let onLoaded: (Synced<Dashboard>) -> Void

    init(accounts: any AccountRepository, onLoaded: @escaping (Synced<Dashboard>) -> Void = { _ in }) {
        self.accounts = accounts
        self.onLoaded = onLoaded
    }

    func load() async {
        let result = await capture { try await accounts.dashboard() }
        state.finish(result)
        switch result {
        case .success(let dashboard):
            refreshError = nil
            onLoaded(dashboard)
        case .failure(let error) where !error.isCancellation:
            refreshError = error.userMessage
        case .failure: break
        }
    }
}
