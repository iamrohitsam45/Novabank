import SwiftUI

enum AuthRoute: Hashable { case login, signUp, forgotPassword, legal(LegalDocument) }

private struct AuthPage<Content: View>: View {
    let title: LocalizedStringKey
    var error: String?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.subheadline).foregroundStyle(Palette.danger).novaCard().accessibilityIdentifier("authError")
                }
                content
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .novaScreen(title, large: true)
        .sensoryFeedback(.error, trigger: error) { _, new in new != nil }
    }
}

struct LoginView: View {
    @State private var model: LoginModel
    @Binding var path: [AuthRoute]
    private let auth: any AuthRepository

    init(app: AppContainer, path: Binding<[AuthRoute]>) {
        auth = app.dependencies.auth
        _path = path
        _model = State(initialValue: LoginModel(auth: app.dependencies.auth) { app.session.didSignIn($0, password: $1) })
    }

    var body: some View {
        AuthPage(title: "Log in", error: model.error) {
            NovaTextField(label: "Email", text: $model.email, keyboard: .emailAddress, contentType: .username).accessibilityIdentifier("email")
            NovaSecureField(label: "Password", text: $model.password).accessibilityIdentifier("password")
            AsyncButton(title: "Log in", isBusy: model.isBusy) { await model.submit() }
                .buttonStyle(.novaPrimary).disabled(!model.canSubmit).accessibilityIdentifier("submitLogin")
            Button("Forgot password?") { path.append(.forgotPassword) }.frame(maxWidth: .infinity, minHeight: Layout.minimumTarget)
        }
        .sheet(item: $model.challenge) { OTPView(challenge: $0, auth: auth) { model.finish($0) } }
    }
}

struct SignUpView: View {
    @State private var model: SignUpModel
    @Binding var path: [AuthRoute]
    private let auth: any AuthRepository

    init(app: AppContainer, path: Binding<[AuthRoute]>) {
        auth = app.dependencies.auth
        _path = path
        _model = State(initialValue: SignUpModel(auth: app.dependencies.auth) { app.session.didSignIn($0, password: $1) })
    }

    var body: some View {
        AuthPage(title: "Create account", error: model.error) {
            NovaTextField(label: "Full name", text: $model.fullName, contentType: .name, capitalisation: .words).accessibilityIdentifier("fullName")
            NovaTextField(label: "Email", text: $model.email, hint: "Any address works. No email is sent.", keyboard: .emailAddress, contentType: .username).accessibilityIdentifier("email")
            NovaSecureField(label: "Password", text: $model.password, error: model.passwordHint, hint: "At least 10 characters, with a letter and a number.", contentType: .newPassword).accessibilityIdentifier("password")
            Toggle("I understand this is a simulated bank and accept the terms.", isOn: $model.hasAcceptedTerms).accessibilityIdentifier("acceptTerms")
            HStack {
                Button("Terms") { path.append(.legal(.terms)) }
                Spacer()
                Button("Privacy policy") { path.append(.legal(.privacy)) }
            }
            .frame(minHeight: Layout.minimumTarget)
            AsyncButton(title: "Continue", isBusy: model.isBusy) { await model.submit() }
                .buttonStyle(.novaPrimary).disabled(!model.canSubmit).accessibilityIdentifier("submitSignUp")
        }
        .sheet(item: $model.challenge) { OTPView(challenge: $0, auth: auth) { model.finish($0) } }
    }
}

extension OTPChallenge: Identifiable {}

struct DemoCodeNote: View {
    let code: String?
    var body: some View {
        if let code {
            Label("Demo code: \(code). A real bank would send this by SMS.", systemImage: "info.circle.fill").font(.subheadline).novaCard()
        }
    }
}

struct OTPView: View {
    @State private var model: OTPModel
    @Environment(\.dismiss) private var dismiss

    init(challenge: OTPChallenge, auth: any AuthRepository, onVerified: @escaping (SessionUser) -> Void) {
        _model = State(initialValue: OTPModel(challenge: challenge, auth: auth, onVerified: onVerified))
    }

    var body: some View {
        NavigationStack {
            AuthPage(title: "Enter your code", error: model.error) {
                DemoCodeNote(code: model.challenge.demoCode)
                OTPField(code: $model.code)
                Text("Valid until \(model.challenge.expiresAt.formatted(date: .omitted, time: .shortened)).").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                AsyncButton(title: "Verify", isBusy: model.isBusy) { await model.submit() }
                    .buttonStyle(.novaPrimary).disabled(!model.canSubmit).accessibilityIdentifier("verifyOTP")
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .interactiveDismissDisabled(model.isBusy)
    }
}

struct PasswordResetView: View {
    @State private var model: PasswordResetModel
    @Binding var path: [AuthRoute]

    init(app: AppContainer, path: Binding<[AuthRoute]>) {
        _path = path
        _model = State(initialValue: PasswordResetModel(auth: app.dependencies.auth))
    }

    var body: some View {
        AuthPage(title: "Reset password", error: model.error) {
            if model.isDone {
                Label("Your password was changed and all devices were signed out.", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.emerald)
                Button("Back to log in") { path = [.login] }.buttonStyle(.novaPrimary)
            } else if let challenge = model.challenge {
                DemoCodeNote(code: challenge.demoCode)
                OTPField(code: $model.code)
                NovaSecureField(label: "New password", text: $model.newPassword, error: model.passwordHint, contentType: .newPassword)
                AsyncButton(title: "Change password", isBusy: model.isBusy) { await model.reset() }.buttonStyle(.novaPrimary).disabled(!model.canReset)
            } else {
                Text("Enter your email. If it has an account, you get a code to set a new password.").foregroundStyle(Palette.secondaryText)
                NovaTextField(label: "Email", text: $model.email, keyboard: .emailAddress, contentType: .username)
                AsyncButton(title: "Send code", isBusy: model.isBusy) { await model.requestCode() }.buttonStyle(.novaPrimary).disabled(!model.canRequest)
            }
        }
    }
}

struct PINSetupView: View {
    @Environment(AppContainer.self) private var app
    let hasServerPIN: Bool

    var body: some View {
        PINSetupForm(model: PINSetupModel(hasServerPIN: hasServerPIN, needsPassword: app.session.needsPasswordForPIN) { [session = app.session] pin, password in
            try await session.setUpPIN(pin, password: password)
        })
    }
}

private struct PINSetupForm: View {
    @Environment(AppContainer.self) private var app
    @State var model: PINSetupModel

    private var title: LocalizedStringKey {
        model.hasServerPIN ? "Enter your PIN" : model.step == .enter ? "Create a PIN" : "Repeat your PIN"
    }

    var body: some View {
        NavigationStack {
            AuthPage(title: title, error: model.error) {
                Text(model.hasServerPIN ? "Use your NovaBank PIN to set up this device." : "You use this PIN to open the app and confirm payments.").foregroundStyle(Palette.secondaryText)
                if model.needsPassword { NovaSecureField(label: "Password", text: $model.password) }
                OTPField(code: $model.pin, isSecure: true, label: "6-digit PIN").id(model.step)
                if model.isBusy { ProgressView().frame(maxWidth: .infinity) }
                Button("Log out") { Task { await app.session.signOut() } }.frame(maxWidth: .infinity, minHeight: Layout.minimumTarget)
            }
            .onChange(of: model.pin) { _, pin in if pin.count == 6 { Task { await model.submit() } } }
        }
    }
}

struct LockView: View {
    @Environment(AppContainer.self) private var app
    @State private var pin = ""
    @State private var isChecking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(Palette.blue).padding(.top, 70).accessibilityHidden(true)
                Text("Unlock NovaBank").font(.title.bold()).accessibilityAddTraits(.isHeader)
                OTPField(code: $pin, isSecure: true, label: "6-digit PIN")
                if let error = app.session.unlockError { Text(verbatim: error).font(.subheadline).foregroundStyle(Palette.danger).accessibilityIdentifier("unlockError") }
                if isChecking { ProgressView() }
                if app.session.canUseBiometrics {
                    Button { Task { await app.session.unlockWithBiometrics() } } label: {
                        Label("Use \(app.session.biometryKind.title)", systemImage: app.session.biometryKind.symbol)
                    }
                    .buttonStyle(.novaSecondary)
                }
                Button("Log out") { Task { await app.session.signOut() } }.frame(minHeight: Layout.minimumTarget)
            }
            .padding()
        }
        .background(Palette.background.ignoresSafeArea())
        .sensoryFeedback(.error, trigger: app.session.unlockError) { _, new in new != nil }
        .task { await app.session.unlockWithBiometrics() }
        .onChange(of: pin) { _, value in
            guard value.count == 6, !isChecking else { return }
            isChecking = true
            Task {
                await app.session.unlock(pin: value)
                pin = ""
                isChecking = false
            }
        }
    }
}
