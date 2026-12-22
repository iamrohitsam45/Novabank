import Foundation
import Observation

@MainActor
@Observable
final class LoginModel {
    var email = ""
    var password = ""
    private(set) var isBusy = false
    private(set) var error: String?
    var challenge: OTPChallenge?

    private let auth: any AuthRepository
    private let onSignedIn: (SessionUser, String) -> Void

    init(auth: any AuthRepository, onSignedIn: @escaping (SessionUser, String) -> Void) {
        self.auth = auth
        self.onSignedIn = onSignedIn
    }

    var canSubmit: Bool { CredentialRules.isEmail(email) && !password.isEmpty && !isBusy }

    func submit() async {
        guard canSubmit else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            switch try await auth.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password) {
            case .signedIn(let user): finish(user)
            case .needsOTP(let challenge): self.challenge = challenge
            }
        } catch {
            if !error.isCancellation { self.error = error.userMessage }
        }
    }

    func finish(_ user: SessionUser) {
        onSignedIn(user, password)
        password = ""
    }
}

@MainActor
@Observable
final class SignUpModel {
    var fullName = ""
    var email = ""
    var password = ""
    var hasAcceptedTerms = false
    private(set) var isBusy = false
    private(set) var error: String?
    var challenge: OTPChallenge?

    private let auth: any AuthRepository
    private let onSignedIn: (SessionUser, String) -> Void

    init(auth: any AuthRepository, onSignedIn: @escaping (SessionUser, String) -> Void) {
        self.auth = auth
        self.onSignedIn = onSignedIn
    }

    var passwordHint: String? { password.isEmpty ? nil : CredentialRules.passwordProblem(password) }
    var canSubmit: Bool {
        !fullName.trimmingCharacters(in: .whitespaces).isEmpty && CredentialRules.isEmail(email)
            && CredentialRules.passwordProblem(password) == nil && hasAcceptedTerms && !isBusy
    }

    func submit() async {
        guard canSubmit else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            challenge = try await auth.register(
                fullName: fullName.trimmingCharacters(in: .whitespaces), email: email.trimmingCharacters(in: .whitespaces), password: password
            )
        } catch {
            if !error.isCancellation { self.error = error.userMessage }
        }
    }

    func finish(_ user: SessionUser) {
        onSignedIn(user, password)
        password = ""
    }
}

@MainActor
@Observable
final class OTPModel {
    static let length = 6
    let challenge: OTPChallenge
    var code = "" {
        didSet {
            let digits = String(code.filter { $0.isASCII && $0.isNumber }.prefix(Self.length))
            if digits != code { code = digits }
        }
    }
    private(set) var isBusy = false
    private(set) var error: String?

    private let auth: any AuthRepository
    private let onVerified: (SessionUser) -> Void

    init(challenge: OTPChallenge, auth: any AuthRepository, onVerified: @escaping (SessionUser) -> Void) {
        self.challenge = challenge
        self.auth = auth
        self.onVerified = onVerified
    }

    var canSubmit: Bool { code.count == Self.length && !isBusy }

    func submit() async {
        guard canSubmit else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            onVerified(try await auth.verifyOTP(challengeID: challenge.id, code: code))
        } catch {
            guard !error.isCancellation else { return }
            self.error = error.userMessage
            code = ""
        }
    }
}

@MainActor
@Observable
final class PasswordResetModel {
    var email = ""
    var code = ""
    var newPassword = ""
    private(set) var challenge: OTPChallenge?
    private(set) var isDone = false
    private(set) var isBusy = false
    private(set) var error: String?
    private let auth: any AuthRepository

    init(auth: any AuthRepository) { self.auth = auth }

    var canRequest: Bool { CredentialRules.isEmail(email) && !isBusy }
    var canReset: Bool { code.count == OTPModel.length && CredentialRules.passwordProblem(newPassword) == nil && !isBusy }
    var passwordHint: String? { newPassword.isEmpty ? nil : CredentialRules.passwordProblem(newPassword) }

    func requestCode() async {
        guard canRequest else { return }
        await perform { self.challenge = try await self.auth.requestPasswordReset(email: self.email.trimmingCharacters(in: .whitespaces)) }
    }

    func reset() async {
        guard canReset, let challenge else { return }
        await perform {
            try await self.auth.resetPassword(challengeID: challenge.id, code: self.code, newPassword: self.newPassword)
            self.newPassword = ""
            self.isDone = true
        }
    }

    private func perform(_ work: () async throws -> Void) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do { try await work() } catch { if !error.isCancellation { self.error = error.userMessage } }
    }
}

@MainActor
@Observable
final class PINSetupModel {
    enum Step: Equatable { case enter, repeatPIN }
    private(set) var step = Step.enter
    var pin = ""
    var password = ""
    private var firstPIN = ""
    private(set) var isBusy = false
    private(set) var error: String?

    let hasServerPIN: Bool
    let needsPassword: Bool
    private let save: (String, String?) async throws -> Void

    init(hasServerPIN: Bool, needsPassword: Bool, save: @escaping (String, String?) async throws -> Void) {
        self.hasServerPIN = hasServerPIN
        self.needsPassword = needsPassword && !hasServerPIN
        self.save = save
    }

    /// Runs when six digits are in. A new PIN is typed twice; an existing one is checked once.
    func submit() async {
        guard pin.count == 6, !isBusy else { return }
        error = nil
        if !hasServerPIN {
            if step == .enter {
                if let problem = CredentialRules.pinProblem(pin) { return fail(problem) }
                firstPIN = pin
                pin = ""
                step = .repeatPIN
                return
            }
            guard pin == firstPIN else {
                step = .enter
                return fail("The PINs did not match. Start again.")
            }
        }
        if needsPassword, password.isEmpty { return fail("Enter your password to set a PIN.") }
        isBusy = true
        defer { isBusy = false }
        do {
            try await save(pin, needsPassword ? password : nil)
        } catch {
            step = .enter
            fail(error.userMessage)
        }
    }

    private func fail(_ message: String) {
        error = message
        pin = ""
    }
}
