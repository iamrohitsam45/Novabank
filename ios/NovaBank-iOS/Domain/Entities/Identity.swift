import Foundation

struct SessionUser: Equatable, Sendable {
    let id: String
    let email: String
    let fullName: String
    let hasPIN: Bool
}

struct OTPChallenge: Equatable, Sendable, Hashable {
    let id: String
    let expiresAt: Date
    /// Demo servers return the code because no SMS provider is connected.
    let demoCode: String?
}

enum SignInResult: Equatable, Sendable {
    case signedIn(SessionUser)
    case needsOTP(OTPChallenge)
}

struct AuthTokens: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let sessionID: String
}

/// Proof that the user just confirmed with a PIN or biometrics. Works for one operation.
struct StepUpToken: Equatable, Sendable { let value: String }

/// Identifies one user intent. The same key is reused only to retry that same intent.
struct IdempotencyKey: Equatable, Sendable {
    let value: UUID
    init(_ value: UUID = UUID()) { self.value = value }
}

struct UserProfile: Equatable, Sendable {
    enum Theme: String, CaseIterable, Sendable { case system, light, dark }
    enum Language: String, CaseIterable, Sendable {
        case english = "en", hindi = "hi"
        var title: String { self == .english ? "English" : "हिन्दी" }
    }
    let id: String
    let email: String
    var fullName: String
    var phone: String?
    var city: String?
    var hasPIN: Bool
    var theme: Theme
    var language: Language
    var loginAlerts: Bool
    var transactionAlerts: Bool
    var reminderAlerts: Bool
    var hideBalances: Bool
    var aiInsightsEnabled: Bool
}

/// Only the fields that are set are sent.
struct ProfileChanges: Equatable, Sendable {
    var fullName: String?
    /// `.some(nil)` clears the value.
    var phone: String??
    var city: String??
    var theme: UserProfile.Theme?
    var language: UserProfile.Language?
    var loginAlerts: Bool?
    var transactionAlerts: Bool?
    var reminderAlerts: Bool?
    var hideBalances: Bool?
    var aiInsightsEnabled: Bool?
}

struct DeviceSession: Identifiable, Hashable, Sendable {
    let id: String
    let deviceName: String
    let lastSeenAt: Date
    let isCurrent: Bool
}

struct AppNotification: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let title: String
    let body: String
    let link: URL?
    var isRead: Bool
    let createdAt: Date

    var symbol: String {
        switch kind {
        case "LOGIN_ALERT", "SECURITY": "lock.shield.fill"
        case "PAYMENT_FAILED": "exclamationmark.triangle.fill"
        case "GOAL_REMINDER": "target"
        case "BILL_REMINDER": "calendar.badge.clock"
        case "CARD_STATUS": "creditcard.fill"
        case "MONEY_REQUEST": "hand.raised.fill"
        default: "indianrupeesign.circle.fill"
        }
    }
}

struct NotificationFeed: Sendable {
    let page: Page<AppNotification>
    let unreadCount: Int
}
