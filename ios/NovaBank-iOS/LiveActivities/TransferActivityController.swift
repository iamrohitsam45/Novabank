import ActivityKit
import Foundation

@MainActor
struct TransferActivityController: TransferActivityTracking {
    func start(for transaction: Transaction) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let settlesAt = transaction.settlesAt, settlesAt > .now else { return }
        let attributes = TransferActivityAttributes(reference: transaction.reference, startedAt: .now, settlesAt: settlesAt)
        // Goes stale shortly after the expected end, in case the app never gets to update it.
        let content = ActivityContent(state: TransferActivityAttributes.ContentState(status: .reviewing), staleDate: settlesAt.addingTimeInterval(30))
        _ = try? Activity.request(attributes: attributes, content: content)
    }

    func update(_ transaction: Transaction) {
        guard transaction.status != .pending else { return }
        let reference = transaction.reference
        let state = TransferActivityAttributes.ContentState(status: transaction.status == .completed ? .completed : .returned)
        Task { await Self.end(reference: reference, state: state) }
    }

    static func endAll() { Task { await end(reference: nil, state: nil) } }

    /// Nonisolated, so activities never have to cross from the main actor.
    private nonisolated static func end(reference: String?, state: TransferActivityAttributes.ContentState?) async {
        for activity in Activity<TransferActivityAttributes>.activities where reference == nil || activity.attributes.reference == reference {
            let content = state.map { ActivityContent(state: $0, staleDate: nil) }
            await activity.end(content, dismissalPolicy: state == nil ? .immediate : .after(.now + 60))
        }
    }
}
