import CoreSpotlight
import SwiftUI

struct RootView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isSceneCaptured

    var body: some View {
        Group {
            switch app.session.phase {
            case .launching: SplashView()
            case .onboarding: OnboardingView()
            case .signedOut: WelcomeView()
            case .needsPIN(let hasServerPIN): PINSetupView(hasServerPIN: hasServerPIN)
            // The tabs are removed, not covered, so nothing sensitive stays in the view tree.
            case .locked: LockView()
            case .unlocked: MainTabView()
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.25), value: app.session.phase)
        .background { TouchObserver { app.session.recordActivity() } }
        .overlay { if needsShield { PrivacyShield(isCaptured: isSceneCaptured) } }
        .preferredColorScheme(app.preferences.theme.colorScheme)
        .environment(\.locale, Locale(identifier: app.preferences.language.rawValue))
        .tint(Palette.blue)
        .task { await app.start() }
        .task { await app.network.run() }
        .task { await SpotlightIndex.update() }
        .task {
            while (try? await Task.sleep(for: .seconds(15))) != nil { app.session.checkIdle() }
        }
        .onAppear(perform: connectEntryPoints)
        .onOpenURL { app.open($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { if let url = $0.webpageURL { app.open(url) } }
        .onContinueUserActivity(CSSearchableItemActionType) { if let destination = SpotlightIndex.destination(for: $0) { app.open(destination) } }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                app.session.didEnterBackground()
                NovaBankApp.scheduleRefresh()
            case .active: app.session.willEnterForeground()
            default: break
            }
        }
        .onChange(of: app.session.phase) { _, phase in if phase == .unlocked { app.coordinator.followPending() } }
    }

    /// Covers the app-switcher snapshot, and account screens during recording or mirroring.
    /// iOS has no public way to block a still screenshot, and the app does not pretend otherwise.
    private var needsShield: Bool {
        scenePhase != .active && app.session.phase != .launching || isSceneCaptured && app.session.phase == .unlocked && !app.configuration.isUITesting
    }

    private func connectEntryPoints() {
        AppDelegate.onOpenLink = { [app] in app.open($0) }
        IntentRouter.onOpen = { [app] in app.open($0) }
        PushRegistration.onToken = { [app] token in Task { try? await app.dependencies.notifications.registerPushToken(token) } }
    }
}

struct PrivacyShield: View {
    let isCaptured: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial)
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill").font(.system(size: 44)).foregroundStyle(Palette.blue)
                Text(verbatim: "NovaBank").font(.novaTitle)
                if isCaptured {
                    Text("Your accounts are hidden while the screen is being recorded or shared.").multilineTextAlignment(.center).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(32)
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
    }
}

struct MainTabView: View {
    @Environment(AppContainer.self) private var app

    var body: some View {
        @Bindable var app = app
        @Bindable var coordinator = app.coordinator
        TabView(selection: $coordinator.tab) {
            tab(.home, "Home", "house.fill") { DashboardView(app: app) }
            tab(.payments, "Payments", "arrow.left.arrow.right") { PaymentsHubView() }
            tab(.cards, "Cards", "creditcard.fill") { CardsView(app: app) }
            tab(.analytics, "Spending", "chart.pie.fill") { AnalyticsView(app: app) }
            tab(.profile, "Profile", "person.fill") { ProfileView(app: app) }
        }
        .toast($app.toast)
        .sensoryFeedback(.selection, trigger: coordinator.tab)
        .task { await app.listenForEvents() }
    }

    private func tab(_ tab: AppTab, _ title: LocalizedStringKey, _ symbol: String, @ViewBuilder content: () -> some View) -> some View {
        NavigationStack(path: app.coordinator.binding(for: tab)) {
            content().navigationDestination(for: Route.self) { RouteView(route: $0, app: app) }
        }
        .tabItem { Label(title, systemImage: symbol) }
        .tag(tab)
    }
}

/// The one map from routes to screens.
struct RouteView: View {
    let route: Route
    let app: AppContainer

    var body: some View {
        switch route {
        case .accounts: AccountsView(app: app)
        case .account(let id): AccountDetailView(id: id, app: app)
        case .sendMoney(let prefill): SendMoneyView(app: app, prefill: prefill)
        case .beneficiaries: BeneficiariesView(app: app)
        case .requests: MoneyRequestsView(app: app)
        case .transactions(let accountID, let cardID): TransactionListView(app: app, accountID: accountID, cardID: cardID)
        case .transaction(let id): TransactionDetailView(id: id, app: app)
        case .goals: GoalsView(app: app)
        case .goal(let id): GoalDetailView(id: id, app: app)
        case .bills: BillsView(app: app)
        case .insights: InsightsView(app: app)
        case .notifications: NotificationsView(app: app)
        case .editProfile: EditProfileView(app: app)
        case .security: SecurityView(app: app)
        case .sessions: SessionsView(app: app)
        case .preferences: PreferencesView(app: app)
        case .help: HelpView()
        case .legal(let document): LegalView(document: document)
        }
    }
}
