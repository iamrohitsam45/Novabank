import ActivityKit
import Observation
import SwiftUI
import UIKit
import WidgetKit

/// Composition root: the only place that chooses concrete types.
@MainActor
@Observable
final class AppContainer {
    let configuration: AppConfiguration
    let dependencies: Dependencies
    let session: SessionModel
    let preferences: AppPreferences
    let coordinator = AppCoordinator()
    let revision = DataRevision()
    let network = NetworkMonitor()
    let activity = TransferActivityController()
    var toast: String?

    @ObservationIgnored private let sessionStore: SessionStore
    @ObservationIgnored private let realtime: RealtimeClient?

    static func make(configuration: AppConfiguration = .current()) async -> AppContainer {
        if configuration.isUITesting {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        } else {
            KeychainStore.eraseIfFreshInstall()
        }
        let secureStore: any SecureStore = configuration.isUITesting ? InMemorySecureStore() : KeychainStore()
        // If the database cannot open, the app still works, just without offline data.
        let cache: any CacheStore = (configuration.isUITesting ? nil : try? await SwiftDataCache.make(store: secureStore)) ?? InMemoryCacheStore()
        return AppContainer(configuration: configuration, secureStore: secureStore, cache: cache)
    }

    init(configuration: AppConfiguration, secureStore: any SecureStore, cache: any CacheStore) {
        var transport: any HTTPTransport = URLSessionTransport()
        #if DEBUG
        if configuration.usesDemoServer { transport = DemoServer() }
        #endif
        let store = SessionStore(store: secureStore)
        let preferences = AppPreferences()
        let coordinator = coordinator
        dependencies = .live(
            baseURL: configuration.apiBaseURL, transport: transport, secureStore: secureStore, cache: cache, session: store, deviceName: UIDevice.current.model,
            hasher: PBKDF2Hasher(), biometrics: LocalBiometrics(), deviceKey: SecureEnclaveSigner(store: secureStore)
        )
        session = SessionModel(dependencies: dependencies, hasSeenOnboarding: { preferences.hasSeenOnboarding }, onSignOut: {
            // Leave nothing of this person behind, on screen or on the Lock Screen.
            coordinator.reset()
            preferences.resetPersonalChoices()
            WidgetSnapshot.erase()
            WidgetCenter.shared.reloadAllTimelines()
            TransferActivityController.endAll()
            LocalNotifications.removeAll()
        })
        self.configuration = configuration
        self.preferences = preferences
        sessionStore = store
        realtime = configuration.usesDemoServer ? nil : RealtimeClient(baseURL: configuration.apiBaseURL, session: store)
    }

    func start() async {
        await sessionStore.setExpirationHandler { [weak self] in await self?.session.sessionExpired() }
        await session.start()
    }

    /// Runs while the app is unlocked. Ends by itself when the view's task is cancelled.
    func listenForEvents() async {
        guard let realtime else { return }
        for await event in realtime.events() {
            switch event {
            case .transactionUpdated: revision.bump()
            case .notificationCreated:
                revision.bump()
                await showLatestNotificationLocally()
            case .sessionRevoked: await session.sessionExpired()
            }
        }
    }

    /// Without APNs, new alerts still appear as local notifications while the app is connected.
    private func showLatestNotificationLocally() async {
        guard !PushRegistration.isRemoteAvailable, let latest = try? await dependencies.notifications.feed(cursor: nil).page.items.first, !latest.isRead else { return }
        await LocalNotifications.show(latest)
    }

    func open(_ url: URL) {
        if let destination = DeepLink.destination(for: url) { open(destination) }
    }
    func open(_ destination: Destination) { coordinator.open(destination, isUnlocked: session.phase == .unlocked) }

    func updateWidgets(from dashboard: Dashboard) async {
        let goal = try? await dependencies.planning.goals().first { !$0.isCompleted }
        // The person may have signed out while goals were loading.
        guard session.user != nil || session.phase == .unlocked else { return }
        let showAmounts = preferences.showAmountsInWidgets
        WidgetSnapshot(
            balanceMinor: showAmounts ? dashboard.totalAvailable.minor : nil, spentMinor: showAmounts ? dashboard.expenses.minor : nil,
            spentPercentage: dashboard.income > .zero ? Int(min(999, dashboard.expenses.minor * 100 / dashboard.income.minor)) : nil,
            topCategory: dashboard.topCategories.first?.category.title, goal: goal.map { .init(name: $0.name, percentage: $0.percentage) }, updatedAt: .now
        ).save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Background refresh. Fails harmlessly if the phone is locked, because the tokens are unreadable then.
    func refreshInBackground() async {
        guard dependencies.pinVerifier.isSet, let dashboard = try? await dependencies.accounts.dashboard(), !dashboard.isFromCache else { return }
        let showAmounts = preferences.showAmountsInWidgets
        guard var snapshot = WidgetSnapshot.load() else { return }
        snapshot.balanceMinor = showAmounts ? dashboard.value.totalAvailable.minor : nil
        snapshot.spentMinor = showAmounts ? dashboard.value.expenses.minor : nil
        snapshot.updatedAt = .now
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
