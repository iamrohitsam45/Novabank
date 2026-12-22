import Observation
import SwiftUI

enum Route: Hashable {
    case accounts, account(id: String)
    case sendMoney(TransferPrefill?), beneficiaries, requests
    case transactions(accountID: String?, cardID: String?), transaction(id: String)
    case goals, goal(id: String), bills, insights, notifications
    case editProfile, security, sessions, preferences, help, legal(LegalDocument)
}

/// Owns navigation. Views ask for a route and never build each other.
@MainActor
@Observable
final class AppCoordinator {
    var tab = AppTab.home
    var paths: [AppTab: [Route]] = [:]
    /// A link that arrived while the app was locked. Followed after unlocking.
    private var pending: Destination?

    func binding(for tab: AppTab) -> Binding<[Route]> {
        Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 }
    }

    func push(_ route: Route) { paths[tab, default: []].append(route) }
    func pop() { _ = paths[tab]?.popLast() }
    func popToRoot() { paths[tab] = [] }

    func open(_ destination: Destination, isUnlocked: Bool) {
        guard isUnlocked else { return pending = destination }
        go(to: destination)
    }

    func followPending() {
        guard let destination = pending else { return }
        pending = nil
        go(to: destination)
    }

    func reset() {
        tab = .home
        paths = [:]
        pending = nil
    }

    private func go(to destination: Destination) {
        switch destination {
        case .home: show(.home)
        case .cards, .card: show(.cards)
        case .analytics: show(.analytics)
        case .sendMoney: show(.payments, .sendMoney(nil))
        case .requests: show(.payments, .requests)
        case .bills: show(.payments, .bills)
        case .transactions: show(.home, .transactions(accountID: nil, cardID: nil))
        case .transaction(let id): show(.home, .transaction(id: id))
        case .goals: show(.payments, .goals)
        case .goal(let id): show(.payments, .goals, .goal(id: id))
        case .notifications: show(.home, .notifications)
        case .insights: show(.analytics, .insights)
        case .sessions: show(.profile, .sessions)
        }
    }

    private func show(_ tab: AppTab, _ routes: Route...) {
        self.tab = tab
        paths[tab] = routes
    }
}
