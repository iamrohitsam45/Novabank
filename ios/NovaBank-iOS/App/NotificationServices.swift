import UIKit
import UserNotifications

@MainActor
enum PushRegistration {
    /// True once Apple has issued a device token, which needs the push entitlement and a paid team.
    private(set) static var isRemoteAvailable = false
    static var onToken: ((String) -> Void)?

    static func requestPermission() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    static func received(_ token: Data) {
        isRemoteAvailable = true
        onToken?(token.map { String(format: "%02x", $0) }.joined())
    }
}

enum LocalNotifications {
    /// Titles only, like the server's push messages: details stay behind the app lock.
    static func show(_ notification: AppNotification) async {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = String(localized: "Open NovaBank to see the details.")
        content.sound = .default
        if let link = notification.link { content.userInfo = ["link": link.absoluteString] }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    /// Local fallback for bill reminders: 9 am, two days before the due date.
    static func scheduleReminders(for billers: [SavedBiller]) async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        for biller in billers {
            guard let text = biller.nextDueDate, let due = APIClient.parseDate(text + "T00:00:00Z"), let day = Calendar.current.date(byAdding: .day, value: -2, to: due) else { continue }
            var date = Calendar.current.dateComponents([.year, .month, .day], from: day)
            date.hour = 9
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Bill due soon")
            content.body = String(localized: "Open NovaBank to see the details.")
            content.userInfo = ["link": "novabank://bills"]
            let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "bill-\(biller.id)", content: content, trigger: trigger))
        }
    }

    static func removeAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static var onOpenLink: ((URL) -> Void)? {
        didSet {
            if let link = earlyLink { onOpenLink?(link) }
            earlyLink = nil
        }
    }
    /// A tapped notification can launch the app before anything is ready to handle it.
    private static var earlyLink: URL?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) { PushRegistration.received(deviceToken) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["link"] as? String, let url = URL(string: text) else { return }
        await MainActor.run {
            if let handler = Self.onOpenLink { handler(url) } else { Self.earlyLink = url }
        }
    }
}
