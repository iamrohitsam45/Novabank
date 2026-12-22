import AppIntents
import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers

/// Places Siri, Shortcuts and Spotlight can open. No intent reads balances or moves money.
enum ShortcutDestination: String, AppEnum, CaseIterable {
    case sendMoney, cards, bills, goals, analytics, transactions

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [ShortcutDestination: DisplayRepresentation] = [
        .sendMoney: "Send money", .cards: "Cards", .bills: "Bills", .goals: "Savings goals", .analytics: "Spending", .transactions: "Transactions",
    ]

    var destination: Destination {
        switch self {
        case .sendMoney: .sendMoney
        case .cards: .cards
        case .bills: .bills
        case .goals: .goals
        case .analytics: .analytics
        case .transactions: .transactions
        }
    }
    var title: String {
        switch self {
        case .sendMoney: "Send money"
        case .cards: "Manage cards"
        case .bills: "Pay bills"
        case .goals: "Savings goals"
        case .analytics: "Spending analytics"
        case .transactions: "Transactions"
        }
    }
}

/// Carries an intent's request to the running app.
@MainActor
enum IntentRouter {
    static var onOpen: ((Destination) -> Void)? {
        didSet {
            if let waiting { onOpen?(waiting) }
            waiting = nil
        }
    }
    private static var waiting: Destination?
    static func open(_ destination: Destination) {
        if let onOpen { onOpen(destination) } else { waiting = destination }
    }
}

struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open NovaBank screen"
    static let description = IntentDescription("Opens a screen in NovaBank. You still need to unlock the app.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen") var screen: ShortcutDestination

    init() {}
    init(_ screen: ShortcutDestination) { self.screen = screen }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.open(screen.destination)
        return .result()
    }
}

struct NovaBankShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenScreenIntent(.sendMoney), phrases: ["Send money with \(.applicationName)"], shortTitle: "Send money", systemImageName: "paperplane.fill")
        AppShortcut(intent: OpenScreenIntent(.cards), phrases: ["Manage my \(.applicationName) card"], shortTitle: "Cards", systemImageName: "creditcard.fill")
        AppShortcut(intent: OpenScreenIntent(.analytics), phrases: ["Show my \(.applicationName) spending"], shortTitle: "Spending", systemImageName: "chart.pie.fill")
    }
}

enum SpotlightIndex {
    private static let prefix = "screen."

    /// Indexes screen names only. Nothing about accounts, people or amounts goes to Spotlight.
    static func update() async {
        let items = ShortcutDestination.allCases.map { screen in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = screen.title
            attributes.contentDescription = "NovaBank"
            return CSSearchableItem(uniqueIdentifier: prefix + screen.rawValue, domainIdentifier: "screens", attributeSet: attributes)
        }
        try? await CSSearchableIndex.default().indexSearchableItems(items)
    }

    static func destination(for activity: NSUserActivity) -> Destination? {
        guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, id.hasPrefix(prefix) else { return nil }
        return ShortcutDestination(rawValue: String(id.dropFirst(prefix.count)))?.destination
    }
}
