import CommonCrypto
import Foundation

/// A six-digit PIN has little entropy, so each guess is made expensive. The Keychain's
/// this-device-only protection is what really keeps the hash out of reach.
struct PBKDF2Hasher: PINHasher {
    var rounds: UInt32 = 210_000

    func hash(pin: String, salt: Data) throws -> Data {
        var output = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), pin, pin.utf8.count, [UInt8](salt), salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), rounds, &output, output.count
        )
        guard status == kCCSuccess else { throw AppError.storage }
        return Data(output)
    }
}
