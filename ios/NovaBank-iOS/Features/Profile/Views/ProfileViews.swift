import SwiftUI

struct ProfileView: View {
    private let app: AppContainer
    @State private var model: ProfileModel
    @State private var isLoggingOut = false

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: ProfileModel(profile: app.dependencies.profile) { app.preferences.apply($0) })
    }

    var body: some View {
        List {
            Section {
                LoadableView(state: model.state, retry: model.load) { profile in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: profile.fullName).font(.novaTitle)
                        Text(verbatim: profile.email).font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                }
                link("Edit profile", "person.crop.circle", .editProfile)
            }
            Section {
                link("Security", "lock.shield", .security)
                link("Signed-in devices", "iphone", .sessions)
                link("Preferences and privacy", "slider.horizontal.3", .preferences)
            }
            Section {
                link("Help and FAQ", "questionmark.circle", .help)
                link("Terms and conditions", "doc.text", .legal(.terms))
                link("Privacy policy", "hand.raised", .legal(.privacy))
            }
            Section {
                Button("Log out", role: .destructive) { isLoggingOut = true }.accessibilityIdentifier("logout")
            } footer: {
                Text("NovaBank is a portfolio simulation, not a bank.")
            }
        }
        .scrollContentBackground(.hidden)
        .novaScreen("Profile", large: true)
        .task(id: app.revision.value) { await model.load() }
        .confirmationDialog("Log out of NovaBank?", isPresented: $isLoggingOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) { Task { await app.session.signOut() } }.accessibilityIdentifier("confirmLogout")
        } message: {
            Text("Data saved on this device for offline viewing is erased.")
        }
    }

    private func link(_ title: LocalizedStringKey, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) { Label(title, systemImage: symbol) }
    }
}

struct EditProfileView: View {
    private let app: AppContainer
    @State private var model: ProfileModel
    @State private var name = ""
    @State private var phone = ""
    @State private var city = ""

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: ProfileModel(profile: app.dependencies.profile))
    }

    private var isPhoneValid: Bool { phone.isEmpty || phone.wholeMatch(of: /\+?\d{8,15}/) != nil }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { _ in
                VStack(alignment: .leading, spacing: 18) {
                    NovaTextField(label: "Full name", text: $name, contentType: .name, capitalisation: .words)
                    NovaTextField(label: "Phone (optional)", text: $phone, error: isPhoneValid ? nil : String(localized: "Use 8 to 15 digits."), hint: "Use a made-up number.", keyboard: .phonePad)
                    NovaTextField(label: "City (optional)", text: $city, capitalisation: .words)
                    AsyncButton(title: "Save") {
                        let changes = ProfileChanges(fullName: name.trimmingCharacters(in: .whitespaces), phone: .some(phone.isEmpty ? nil : phone), city: .some(city.isEmpty ? nil : city))
                        if await model.update(changes) {
                            app.revision.bump()
                            app.coordinator.pop()
                        }
                    }
                    .buttonStyle(.novaPrimary).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !isPhoneValid)
                }
            }
            .padding()
        }
        .novaScreen("Edit profile")
        .errorAlert($model.message)
        .task {
            await model.load()
            guard let profile = model.state.value else { return }
            (name, phone, city) = (profile.fullName, profile.phone ?? "", profile.city ?? "")
        }
    }
}

struct SecurityView: View {
    private enum Sheet: String, Identifiable { case password, pin, biometrics, delete; var id: Self { self } }

    private let app: AppContainer
    @State private var model: SecurityModel
    @State private var sheet: Sheet?
    @State private var password = ""
    @State private var secret = ""

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: SecurityModel(dependencies: app.dependencies))
    }

    var body: some View {
        List {
            Section {
                Button("Change password") { show(.password) }
                Button("Change app PIN") { show(.pin) }
            }
            Section {
                if model.biometryKind == .none {
                    Text("Face ID or Touch ID is not set up on this device.").foregroundStyle(Palette.secondaryText)
                } else {
                    Toggle(isOn: Binding { model.isBiometricsOn } set: { on in if on { show(.biometrics) } else { Task { await model.disableBiometrics() } } }) {
                        Label("Use \(model.biometryKind.title)", systemImage: model.biometryKind.symbol)
                    }
                }
            } footer: {
                Text("Opens the app and confirms payments. A key in this phone's Secure Enclave signs each payment, and the server checks it. Your PIN always works too.")
            }
            Section {
                Button("Delete demo account", role: .destructive) { show(.delete) }
            }
        }
        .scrollContentBackground(.hidden)
        .novaScreen("Security")
        .sheet(item: $sheet, onDismiss: clear) { form(for: $0) }
    }

    private func show(_ next: Sheet) {
        model.error = nil
        sheet = next
    }
    private func clear() { (password, secret) = ("", "") }

    @ViewBuilder private func form(for sheet: Sheet) -> some View {
        switch sheet {
        case .password:
            FormSheet(title: "Change password") {
                NovaSecureField(label: "Current password", text: $password, error: model.error)
                NovaSecureField(label: "New password", text: $secret, error: secret.isEmpty ? nil : CredentialRules.passwordProblem(secret), contentType: .newPassword)
                submit("Change password", isReady: CredentialRules.passwordProblem(secret) == nil, toast: "Password changed. Other devices were signed out.") { await model.changePassword(current: password, new: secret) }
            }
        case .pin:
            FormSheet(title: "Change app PIN") {
                NovaSecureField(label: "Password", text: $password, error: model.error)
                Text("New PIN").font(.novaHeadline)
                OTPField(code: $secret, isSecure: true, label: "New 6-digit PIN")
                if secret.count == 6, let problem = CredentialRules.pinProblem(secret) { Text(verbatim: problem).font(.novaCaption).foregroundStyle(Palette.danger) }
                submit("Change PIN", isReady: CredentialRules.pinProblem(secret) == nil, toast: "PIN changed. Turn biometrics on again if you use them.") { await model.changePIN(password: password, pin: secret) }
            }
        case .biometrics:
            FormSheet(title: "Turn on biometrics") {
                Text("Enter your PIN to link this device.").foregroundStyle(Palette.secondaryText)
                OTPField(code: $secret, isSecure: true, label: "6-digit PIN")
                if let error = model.error { Text(verbatim: error).font(.novaCaption).foregroundStyle(Palette.danger) }
                submit("Turn on", isReady: secret.count == 6, needsPassword: false, toast: "Biometrics are on.") { await model.enableBiometrics(pin: secret) }
            }
        case .delete:
            FormSheet(title: "Delete demo account") {
                Label("Your personal details are erased and you cannot sign in again. This cannot be undone.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.danger)
                NovaSecureField(label: "Password", text: $password, error: model.error)
                AsyncButton(title: "Delete my account", isBusy: model.isBusy) {
                    if await model.deleteAccount(password: password) {
                        self.sheet = nil
                        await app.session.signOut(notice: String(localized: "Your demo account was deleted."))
                    }
                }
                .buttonStyle(.novaDestructive).disabled(password.isEmpty)
            }
        }
    }

    private func submit(_ title: LocalizedStringKey, isReady: Bool, needsPassword: Bool = true, toast: String.LocalizationValue, action: @escaping @MainActor () async -> Bool) -> some View {
        AsyncButton(title: title, isBusy: model.isBusy) {
            guard await action() else { return }
            sheet = nil
            app.toast = String(localized: toast)
        }
        .buttonStyle(.novaPrimary).disabled(!isReady || needsPassword && password.isEmpty)
    }
}

struct SessionsView: View {
    @State private var model: DeviceSessionsModel

    init(app: AppContainer) { _model = State(initialValue: DeviceSessionsModel(profile: app.dependencies.profile)) }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { sessions in
                VStack(spacing: 12) {
                    ForEach(sessions) { session in
                        HStack(spacing: 12) {
                            IconBadge(symbol: "iphone", colour: session.isCurrent ? Palette.emerald : Palette.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: session.deviceName).font(.body.weight(.medium))
                                Text(session.isCurrent ? "This device" : "Last used \(session.lastSeenAt.formatted(date: .abbreviated, time: .shortened))").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                            }
                            Spacer()
                            if !session.isCurrent { Button("Sign out", role: .destructive) { Task { await model.revoke(session) } }.accessibilityLabel("Sign out \(session.deviceName)") }
                        }
                        .novaCard()
                    }
                    if sessions.count > 1 { AsyncButton(title: "Sign out all other devices") { await model.revokeOthers() }.buttonStyle(.novaDestructive) }
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Signed-in devices")
        .task { await model.load() }
        .errorAlert($model.error)
    }
}

struct PreferencesView: View {
    private let app: AppContainer
    @State private var model: ProfileModel

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: ProfileModel(profile: app.dependencies.profile) { app.preferences.apply($0) })
    }

    var body: some View {
        @Bindable var preferences = app.preferences
        List {
            if let profile = model.state.value {
                Section("Appearance") {
                    Picker("Theme", selection: Binding { profile.theme } set: { change(ProfileChanges(theme: $0)) }) {
                        Text("Automatic").tag(UserProfile.Theme.system)
                        Text("Light").tag(UserProfile.Theme.light)
                        Text("Dark").tag(UserProfile.Theme.dark)
                    }
                    Picker("Language", selection: Binding { profile.language } set: { change(ProfileChanges(language: $0)) }) {
                        ForEach(UserProfile.Language.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                }
                Section("Notifications") {
                    toggle("Sign-in alerts", profile.loginAlerts) { ProfileChanges(loginAlerts: $0) }
                    toggle("Payment alerts", profile.transactionAlerts) { ProfileChanges(transactionAlerts: $0) }
                    toggle("Bill and goal reminders", profile.reminderAlerts) { ProfileChanges(reminderAlerts: $0) }
                    AsyncButton(title: "Allow notifications on this phone") {
                        app.toast = await PushRegistration.requestPermission() ? String(localized: "Notifications are on.") : String(localized: "Turn notifications on in the Settings app.")
                    }
                }
                Section {
                    toggle("Hide balances", profile.hideBalances) { ProfileChanges(hideBalances: $0) }
                    Toggle("Show amounts in widgets", isOn: $preferences.showAmountsInWidgets)
                    toggle("AI spending summary", profile.aiInsightsEnabled) { ProfileChanges(aiInsightsEnabled: $0) }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Widgets show no amounts unless you turn this on. The AI summary uses monthly category totals only, and only if this server has AI set up.")
                }
            } else {
                LoadableView(state: model.state, retry: model.load) { _ in EmptyView() }
            }
        }
        .scrollContentBackground(.hidden)
        .novaScreen("Preferences")
        .task { await model.load() }
        .errorAlert($model.message)
        .onChange(of: preferences.showAmountsInWidgets) { app.revision.bump() }
    }

    private func change(_ changes: ProfileChanges) { Task { await model.update(changes) } }
    private func toggle(_ title: LocalizedStringKey, _ value: Bool, _ changes: @escaping (Bool) -> ProfileChanges) -> some View {
        Toggle(title, isOn: Binding { value } set: { change(changes($0)) })
    }
}

struct HelpView: View {
    private let questions: [(LocalizedStringKey, LocalizedStringKey)] = [
        ("Is this real money?", "No. NovaBank is a simulation for learning and demos. Every balance is fictional."),
        ("Why is my transfer in review?", "Transfers of ₹50,000 or more to other people wait for a short review. The money is reserved, then sent or returned."),
        ("The app lost connection while paying. Did I pay twice?", "No. Each payment has a unique key. If you tap again, the server recognises it and gives the first result."),
        ("Why can I not pay offline?", "Every payment is checked by the server at that moment. Nothing is saved to be sent later."),
        ("I forgot my PIN.", "Log out from the lock screen and sign in with your password. Then go to Profile, Security, Change app PIN."),
        ("How do I test two people?", "Use the demo accounts in the project README and send money between them."),
    ]

    var body: some View {
        List(questions.indices, id: \.self) { index in
            DisclosureGroup { Text(questions[index].1).foregroundStyle(Palette.secondaryText) } label: { Text(questions[index].0).font(.body.weight(.medium)) }
        }
        .scrollContentBackground(.hidden)
        .novaScreen("Help and FAQ")
    }
}
