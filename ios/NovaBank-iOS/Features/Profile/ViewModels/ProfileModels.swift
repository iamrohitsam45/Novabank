import Foundation
import Observation

@MainActor
@Observable
final class ProfileModel {
    private(set) var state = Loadable<UserProfile>.loading
    var message: String?
    private let profile: any ProfileRepository
    private let onChange: (UserProfile) -> Void

    init(profile: any ProfileRepository, onChange: @escaping (UserProfile) -> Void = { _ in }) {
        self.profile = profile
        self.onChange = onChange
    }

    func load() async {
        state.finish(await capture { try await profile.profile() })
        if let value = state.value { onChange(value) }
    }

    @discardableResult
    func update(_ changes: ProfileChanges) async -> Bool {
        do {
            let updated = try await profile.update(changes)
            state = .loaded(updated)
            onChange(updated)
            return true
        } catch {
            message = error.userMessage
            return false
        }
    }
}

@MainActor
@Observable
final class SecurityModel {
    private(set) var isBusy = false
    private(set) var isBiometricsOn: Bool
    var error: String?
    let biometryKind: BiometryKind
    private let dependencies: Dependencies

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        biometryKind = dependencies.biometrics.kind
        isBiometricsOn = dependencies.deviceKey.isEnrolled
    }

    func changePassword(current: String, new: String) async -> Bool {
        await perform { try await self.dependencies.profile.changePassword(current: current, new: new) }
    }

    /// The server drops all biometric keys when the PIN changes, so the local one goes too.
    func changePIN(password: String, pin: String) async -> Bool {
        await perform {
            try await self.dependencies.profile.setPIN(password: password, pin: pin)
            try self.dependencies.pinVerifier.save(pin: pin)
            self.dependencies.deviceKey.deleteKey()
            self.isBiometricsOn = false
        }
    }

    func enableBiometrics(pin: String) async -> Bool {
        await perform {
            try await self.dependencies.biometrics.authenticate(reason: "Turn on \(self.biometryKind.title) for NovaBank")
            try await self.dependencies.stepUp.enrolBiometrics(pin: pin)
            self.isBiometricsOn = true
        }
    }

    func disableBiometrics() async {
        isBiometricsOn = false
        _ = await perform { try await self.dependencies.stepUp.removeBiometrics() }
    }

    func deleteAccount(password: String) async -> Bool {
        await perform { try await self.dependencies.profile.deleteAccount(password: password) }
    }

    private func perform(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await work()
            return true
        } catch {
            if !error.isCancellation { self.error = error.userMessage }
            return false
        }
    }
}

@MainActor
@Observable
final class DeviceSessionsModel {
    private(set) var state = Loadable<[DeviceSession]>.loading
    var error: String?
    private let profile: any ProfileRepository

    init(profile: any ProfileRepository) { self.profile = profile }

    func load() async { state.finish(await capture { try await profile.sessions() }) }

    func revoke(_ session: DeviceSession) async { await change { try await self.profile.revokeSession(id: session.id) } }
    func revokeOthers() async { await change { _ = try await self.profile.revokeOtherSessions() } }

    private func change(_ work: () async throws -> Void) async {
        do {
            try await work()
            await load()
        } catch {
            self.error = error.userMessage
        }
    }
}
