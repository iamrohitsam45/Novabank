import Foundation
import Observation

/// Decides what the app may show. Views switch on `phase`; nothing else grants access.
@MainActor
@Observable
final class SessionModel {
    enum Phase: Equatable {
        case launching
        case onboarding
        case signedOut
        /// Signed in on the server, but this device has no PIN yet.
        case needsPIN(hasServerPIN: Bool)
        case locked
        case unlocked
    }

    static let backgroundGrace: Duration = .seconds(60)
    static let idleLimit: Duration = .seconds(300)

    private(set) var phase = Phase.launching
    private(set) var user: SessionUser?
    /// Shown once on the welcome screen, for example after the session expired.
    var notice: String?
    private(set) var unlockError: String?

    /// Needed once to create a PIN right after signing in. Memory only, wiped straight after.
    private var passwordForPIN: String?
    private var backgroundedAt: ContinuousClock.Instant?
    private var lastActivity = ContinuousClock.now

    private let dependencies: Dependencies
    private let clock: () -> ContinuousClock.Instant
    private let hasSeenOnboarding: () -> Bool
    private let onSignOut: () -> Void

    init(
        dependencies: Dependencies, hasSeenOnboarding: @escaping () -> Bool, clock: @escaping () -> ContinuousClock.Instant = { .now }, onSignOut: @escaping () -> Void = {}
    ) {
        self.dependencies = dependencies
        self.hasSeenOnboarding = hasSeenOnboarding
        self.clock = clock
        self.onSignOut = onSignOut
    }

    var needsPasswordForPIN: Bool { passwordForPIN == nil }
    var canUseBiometrics: Bool { dependencies.deviceKey.isEnrolled && dependencies.biometrics.kind != .none }
    var biometryKind: BiometryKind { dependencies.biometrics.kind }

    func start() async {
        guard phase == .launching else { return }
        if await dependencies.auth.hasStoredSession() {
            // No local PIN means setup was interrupted. Signing in again is the simple, safe way out.
            phase = dependencies.pinVerifier.isSet ? .locked : .signedOut
        } else {
            phase = hasSeenOnboarding() ? .signedOut : .onboarding
        }
    }

    func finishOnboarding() { if phase == .onboarding { phase = .signedOut } }

    func didSignIn(_ user: SessionUser, password: String?) {
        self.user = user
        notice = nil
        passwordForPIN = password
        phase = .needsPIN(hasServerPIN: user.hasPIN)
    }

    /// Confirms an existing PIN with the server, or creates a new one, then stores a local verifier.
    func setUpPIN(_ pin: String, password: String? = nil) async throws {
        guard case .needsPIN(let hasServerPIN) = phase else { return }
        if hasServerPIN {
            _ = try await dependencies.stepUp.confirm(pin: pin)
        } else {
            guard let password = password ?? passwordForPIN else { throw AppError.sessionExpired }
            try await dependencies.profile.setPIN(password: password, pin: pin)
        }
        try dependencies.pinVerifier.save(pin: pin)
        passwordForPIN = nil
        unlock()
    }

    func unlock(pin: String) async {
        guard phase == .locked else { return }
        let verifier = dependencies.pinVerifier
        // The hash is deliberately slow, so it must not run on the main actor.
        let result = await Task.detached { try? verifier.check(pin) }.value
        switch result {
        case .correct: unlock()
        case .wrong(let left): unlockError = "Wrong PIN. \(left) \(left == 1 ? "try" : "tries") left."
        case .lockedOut, nil: await signOut(notice: "Too many wrong PINs. Please sign in again.")
        }
    }

    func unlockWithBiometrics() async {
        guard phase == .locked, canUseBiometrics else { return }
        do {
            try await dependencies.biometrics.authenticate(reason: "Unlock NovaBank")
            unlock()
        } catch AppError.biometricsCancelled {
            // The person chose the PIN instead.
        } catch {
            unlockError = error.userMessage
        }
    }

    private func unlock() {
        unlockError = nil
        lastActivity = clock()
        phase = .unlocked
    }

    func lock() { if phase == .unlocked { phase = .locked } }

    // MARK: Automatic locking

    func recordActivity() { lastActivity = clock() }

    func checkIdle() {
        if phase == .unlocked, clock() - lastActivity >= Self.idleLimit { lock() }
    }

    func didEnterBackground() { backgroundedAt = clock() }

    func willEnterForeground() {
        if let backgroundedAt, clock() - backgroundedAt >= Self.backgroundGrace { lock() }
        backgroundedAt = nil
        checkIdle()
    }

    // MARK: Ending the session

    func signOut(notice: String? = nil) async {
        // Close the screens first; the network call may be slow or fail.
        phase = .signedOut
        self.notice = notice
        user = nil
        passwordForPIN = nil
        unlockError = nil
        onSignOut()
        await dependencies.auth.signOut()
    }

    /// Called when the server no longer accepts this session.
    func sessionExpired() async {
        guard phase != .signedOut, phase != .onboarding, phase != .launching else { return }
        await signOut(notice: AppError.sessionExpired.message)
    }
}
