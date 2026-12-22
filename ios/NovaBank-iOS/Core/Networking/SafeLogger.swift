import Foundation
#if canImport(OSLog)
import OSLog
#endif

/// Debug-only request log. Identifiers in paths are masked; headers, queries and bodies are never logged.
struct SafeLogger: Sendable {
    func log(method: String, path: String, status: Int?, duration: Duration) {
        #if DEBUG && canImport(OSLog)
        Logger(subsystem: "com.novabank.demo", category: "network")
            .debug("\(method, privacy: .public) \(Self.mask(path), privacy: .public) → \(status ?? 0) in \(duration.description, privacy: .public)")
        #endif
    }

    static func mask(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { UUID(uuidString: String($0)) == nil ? String($0) : ":id" }
            .joined(separator: "/")
    }
}
