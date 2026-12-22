import Foundation

/// What the widgets may know. Amounts are only written here if the person turned that on, so by
/// default there is nothing sensitive to leak from the shared container.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct Goal: Codable, Equatable, Sendable { let name: String; let percentage: Int }

    var balanceMinor: Int64?
    var spentMinor: Int64?
    /// Spending as a percentage of income. Not an amount, so always available.
    var spentPercentage: Int?
    var topCategory: String?
    var goal: Goal?
    var updatedAt: Date

    static let appGroup = "group.com.novabank.demo"
    private static let key = "widgetSnapshot"

    static func load() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
    func save() { UserDefaults(suiteName: Self.appGroup)?.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    static func erase() { UserDefaults(suiteName: appGroup)?.removeObject(forKey: key) }
}
