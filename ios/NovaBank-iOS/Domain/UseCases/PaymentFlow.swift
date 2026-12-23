import Foundation
import Observation

/// Confirms and submits one financial operation. Shared by transfers, bills, goals and card payments.
///
/// The rule that matters: the idempotency key belongs to the user's intent, not to the HTTP call.
/// If the answer is lost we cannot know whether money moved, so "Try again" reuses the key and
/// the server returns the original result instead of paying twice.
@MainActor
@Observable
final class PaymentFlow<Output: Sendable> {
    enum Phase {
        case ready
        case submitting
        case succeeded(Output)
        /// The server said no. Nothing moved.
        case declined(String)
        /// No answer. The payment may or may not have happened.
        case uncertain(String)
    }

    private(set) var phase = Phase.ready
    /// A problem with the confirmation itself, such as a wrong PIN. The payment was not sent.
    private(set) var confirmationError: String?
    private(set) var key = IdempotencyKey()

    private let stepUp: any StepUpRepository
    private let submit: @Sendable (StepUpToken, IdempotencyKey) async throws -> Output
    private let onSuccess: (Output) -> Void

    init(
        stepUp: any StepUpRepository, submit: @escaping @Sendable (StepUpToken, IdempotencyKey) async throws -> Output,
        onSuccess: @escaping (Output) -> Void = { _ in }
    ) {
        self.stepUp = stepUp
        self.submit = submit
        self.onSuccess = onSuccess
    }

    var isSubmitting: Bool { if case .submitting = phase { true } else { false } }
    var output: Output? { if case .succeeded(let output) = phase { output } else { nil } }

    func confirm(pin: String) async { await run { try await self.stepUp.confirm(pin: pin) } }
    func confirmWithBiometrics() async { await run { try await self.stepUp.confirmWithBiometrics() } }

    private func run(_ authorise: () async throws -> StepUpToken) async {
        // A double tap must not start a second payment.
        guard !isSubmitting, output == nil else { return }
        let previous = phase
        phase = .submitting
        confirmationError = nil

        let token: StepUpToken
        do {
            token = try await authorise()
        } catch {
            // Nothing was sent. If an earlier attempt is unresolved, it still is.
            phase = previous
            if !error.isCancellation { confirmationError = error.userMessage }
            return
        }

        do {
            let output = try await submit(token, key)
            phase = .succeeded(output)
            onSuccess(output)
        } catch let error as AppError where error == .offline || error == .serverUnreachable {
            phase = previous
            confirmationError = error.message
        } catch let error as AppError where !error.isOutcomeUnknown {
            phase = .declined(error.message)
            key = IdempotencyKey()
        } catch {
            phase = .uncertain("We did not get an answer, so this payment may have gone through. Trying again is safe: you will not pay twice.")
        }
    }

    /// Back to the confirmation step after a decline.
    func reset() {
        guard case .declined = phase else { return }
        phase = .ready
    }
}
