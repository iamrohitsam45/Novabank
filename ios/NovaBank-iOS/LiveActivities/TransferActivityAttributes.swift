import ActivityKit
import Foundation

/// Lock Screen content for a transfer in review. Deliberately has no amount and no name.
struct TransferActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Status: String, Codable, Sendable { case reviewing, completed, returned }
        var status: Status
    }
    let reference: String
    let startedAt: Date
    let settlesAt: Date
}
