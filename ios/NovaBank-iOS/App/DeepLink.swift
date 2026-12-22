import Foundation

enum AppTab: String, CaseIterable, Hashable, Sendable { case home, payments, cards, analytics, profile }

/// Every place a link, notification, widget, Siri or Spotlight can open. Contains no account data.
enum Destination: Hashable, Sendable {
    case home, sendMoney, requests, transactions, cards, analytics, goals, bills, notifications, insights, sessions
    case transaction(id: String), card(id: String), goal(id: String)
}

/// Links can come from anywhere, so they only navigate. No link can start or prefill a payment,
/// and nothing opens before the app is unlocked.
enum DeepLink {
    static let scheme = "novabank"
    static let webHosts: Set<String> = ["novabank-api.onrender.com"]

    /// `novabank://transactions/<uuid>` or `https://<host>/app/transactions/<uuid>`.
    static func destination(for url: URL) -> Destination? {
        var parts = url.pathComponents.filter { $0 != "/" }
        switch url.scheme?.lowercased() {
        case scheme:
            guard let host = url.host() else { return nil }
            parts.insert(host, at: 0)
        case "https":
            guard let host = url.host(), webHosts.contains(host), parts.first == "app" else { return nil }
            parts.removeFirst()
        default: return nil
        }
        guard let section = parts.first, parts.count <= 2 else { return nil }
        guard parts.count == 2 else { return page(section) }
        // Only a real UUID may become part of an API path.
        guard let id = UUID(uuidString: parts[1])?.uuidString.lowercased() else { return nil }
        return switch section {
        case "transactions": .transaction(id: id)
        case "cards": .card(id: id)
        case "goals": .goal(id: id)
        default: nil
        }
    }

    private static func page(_ name: String) -> Destination? {
        switch name {
        case "home": .home
        case "send": .sendMoney
        case "requests": .requests
        case "transactions": .transactions
        case "cards": .cards
        case "analytics": .analytics
        case "goals": .goals
        case "bills": .bills
        case "notifications": .notifications
        case "insights": .insights
        case "sessions": .sessions
        default: nil
        }
    }
}
