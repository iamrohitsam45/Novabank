import CryptoKit
import Foundation
import LocalAuthentication
import Security

struct LocalBiometrics: BiometricAuthenticating {
    var kind: BiometryKind {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
        return switch context.biometryType {
        case .touchID: .touchID
        case .faceID: .faceID
        case .opticID: .opticID
        default: .none
        }
    }

    func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedFallbackTitle = "" // The app offers its own PIN instead.
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) else {
                throw AppError.biometricsCancelled
            }
        } catch let error as LAError {
            throw Self.map(error)
        }
    }

    static func map(_ error: LAError) -> AppError {
        switch error.code {
        case .userCancel, .appCancel, .systemCancel, .userFallback: .biometricsCancelled
        default: .biometricsUnavailable
        }
    }
}

/// A P-256 key that never leaves the Secure Enclave. `.biometryCurrentSet` destroys access to it
/// when faces or fingers are added, so someone who enrols their own face cannot confirm payments.
struct SecureEnclaveSigner: DeviceKeySigning {
    let store: any SecureStore

    var isEnrolled: Bool { SecureEnclave.isAvailable && ((try? store.data(for: .deviceKey)) ?? nil) != nil }

    func createKey() throws -> String {
        guard SecureEnclave.isAvailable,
              let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil)
        else { throw AppError.biometricsUnavailable }
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
            // This is an encrypted handle that only this Secure Enclave can open, not the key itself.
            try store.set(key.dataRepresentation, for: .deviceKey)
            return key.publicKey.x963Representation.base64EncodedString()
        } catch {
            throw AppError.biometricsUnavailable
        }
    }

    func sign(_ challenge: String, reason: String) async throws -> String {
        guard let handle = try store.data(for: .deviceKey) else { throw AppError.biometricsUnavailable }
        // Signing blocks while Face ID is on screen, so it runs away from the caller's actor.
        return try await Task.detached(priority: .userInitiated) {
            let context = LAContext()
            context.localizedReason = reason
            do {
                let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle, authenticationContext: context)
                return try key.signature(for: Data(challenge.utf8)).derRepresentation.base64EncodedString()
            } catch let error as LAError {
                throw LocalBiometrics.map(error)
            } catch {
                throw AppError.biometricsUnavailable
            }
        }.value
    }

    func deleteKey() { try? store.remove(.deviceKey) }
}
