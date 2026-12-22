import SwiftUI

struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        ZStack {
            Palette.hero.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 60, weight: .semibold)).foregroundStyle(Color(red: 0.24, green: 0.86, blue: 0.59))
                Text(verbatim: "NovaBank").font(.largeTitle.bold()).foregroundStyle(.white)
            }
            .scaleEffect(isShown || reduceMotion ? 1 : 0.85)
            .opacity(isShown || reduceMotion ? 1 : 0)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.5)) { isShown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("NovaBank is opening")
    }
}

struct OnboardingView: View {
    @Environment(AppContainer.self) private var app
    @State private var page = 0

    private struct Page { let symbol: String; let title: LocalizedStringKey; let text: LocalizedStringKey }
    private let pages = [
        Page(symbol: "indianrupeesign.circle.fill", title: "All your money, one view", text: "See balances, cards and spending as soon as you unlock the app."),
        Page(symbol: "lock.shield.fill", title: "You confirm every payment", text: "Each payment needs your PIN or Face ID, and cannot be sent twice by accident."),
        Page(symbol: "target", title: "Save for what matters", text: "Set a goal and see how much to put aside each month."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: finish).frame(minHeight: Layout.minimumTarget).accessibilityIdentifier("skipOnboarding")
            }
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    ScrollView {
                        VStack(spacing: 20) {
                            Image(systemName: pages[index].symbol)
                                .font(.system(size: 84)).foregroundStyle(Palette.blue)
                                .symbolEffect(.bounce, value: page == index)
                                .padding(.top, 60)
                                .accessibilityHidden(true)
                            Text(pages[index].title).font(.title.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                            Text(pages[index].text).font(.body).multilineTextAlignment(.center).foregroundStyle(Palette.secondaryText)
                        }
                        .padding(.horizontal, 28)
                        .frame(maxWidth: .infinity)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            Button(page == pages.count - 1 ? "Get started" : "Next") {
                if page < pages.count - 1 { withAnimation { page += 1 } } else { finish() }
            }
            .buttonStyle(.novaPrimary)
        }
        .padding()
        .background(Palette.background.ignoresSafeArea())
    }

    private func finish() {
        app.preferences.hasSeenOnboarding = true
        app.session.finishOnboarding()
    }
}

struct WelcomeView: View {
    @Environment(AppContainer.self) private var app
    @State private var path: [AuthRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "sparkles").font(.system(size: 48, weight: .semibold)).foregroundStyle(Palette.emerald).padding(.top, 70).accessibilityHidden(true)
                    Text("Welcome to NovaBank").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("A simulated bank for learning and demos. No real money, no real accounts.").foregroundStyle(Palette.secondaryText)
                    if let notice = app.session.notice {
                        Label { Text(verbatim: notice) } icon: { Image(systemName: "info.circle.fill") }.font(.subheadline).novaCard()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    Button("Log in") { path.append(.login) }.buttonStyle(.novaPrimary).accessibilityIdentifier("login")
                    Button("Create a demo account") { path.append(.signUp) }.buttonStyle(.novaSecondary).accessibilityIdentifier("signUp")
                }
                .padding()
                .background(Palette.background)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationDestination(for: AuthRoute.self) { route in
                switch route {
                case .login: LoginView(app: app, path: $path)
                case .signUp: SignUpView(app: app, path: $path)
                case .forgotPassword: PasswordResetView(app: app, path: $path)
                case .legal(let document): LegalView(document: document)
                }
            }
        }
    }
}

enum LegalDocument: Hashable { case terms, privacy }

struct LegalView: View {
    let document: LegalDocument

    private var title: LocalizedStringKey { document == .terms ? "Terms and conditions" : "Privacy policy" }
    private var sections: [(LocalizedStringKey, LocalizedStringKey)] {
        switch document {
        case .terms: [
            ("This is a simulation", "NovaBank is a portfolio project. It is not a bank, holds no licence, and moves no real money. Balances, cards and payments are fictional."),
            ("Do not use real details", "Do not enter real bank details, card numbers or a password you use elsewhere."),
            ("No warranty", "The app is provided as is, for education and demonstration. Demo data can be reset or deleted at any time."),
        ]
        case .privacy: [
            ("What is stored", "Your name, email, optional phone and city, and your simulated activity. Passwords and PINs are stored only as Argon2id hashes."),
            ("What stays on this device", "Sign-in tokens stay in the Keychain. Data saved for offline viewing is encrypted and erased when you log out."),
            ("AI summaries", "Off unless you turn them on. If on, only monthly totals per category are sent. Names, accounts, shops and single payments are never sent."),
            ("Deleting your data", "Profile, Security, Delete demo account removes your personal details. Anonymous ledger entries remain so the simulated books balance."),
        ]
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sections[index].0).font(.novaHeadline).accessibilityAddTraits(.isHeader)
                        Text(sections[index].1).foregroundStyle(Palette.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .novaScreen(title)
    }
}
