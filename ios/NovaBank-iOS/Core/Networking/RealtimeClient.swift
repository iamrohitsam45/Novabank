import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum RealtimeEvent: Equatable, Sendable { case transactionUpdated, notificationCreated, sessionRevoked }

/// The few Socket.IO v4 packets this app needs, parsed without a third-party client.
enum SocketPacket: Equatable, Sendable {
    case opened, connected, refused, ping, event(RealtimeEvent), other

    init(_ text: String) {
        switch text {
        case _ where text.hasPrefix("0"): self = .opened
        case "2": self = .ping
        case _ where text.hasPrefix("40"): self = .connected
        case _ where text.hasPrefix("44"): self = .refused
        case _ where text.hasPrefix("42"):
            let payload = (try? JSONSerialization.jsonObject(with: Data(text.dropFirst(2).utf8))) as? [Any]
            switch payload?.first as? String {
            case "transaction.updated": self = .event(.transactionUpdated)
            case "notification.created": self = .event(.notificationCreated)
            case "session.revoked": self = .event(.sessionRevoked)
            default: self = .other
            }
        default: self = .other
        }
    }
}

/// Tells the app when to refetch. Events carry IDs only; all data comes from the REST API.
struct RealtimeClient: Sendable {
    let baseURL: URL
    let session: SessionStore

    /// Reconnects with growing delays until the stream's consumer stops listening.
    func events() -> AsyncStream<RealtimeEvent> {
        AsyncStream { continuation in
            let task = Task {
                var failures = 0
                while !Task.isCancelled {
                    if await connect(continuation) { failures = 0 } else { failures += 1 }
                    try? await Task.sleep(for: .seconds(min(60, 2 << min(failures, 5))))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Returns true if the connection was established before it ended.
    private func connect(_ continuation: AsyncStream<RealtimeEvent>.Continuation) async -> Bool {
        guard let token = await session.current()?.accessToken, var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return false }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/socket.io/"
        components.queryItems = [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        guard let url = components.url, let auth = try? JSONEncoder().encode(["token": token]) else { return false }

        let socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
        var wasConnected = false
        await withTaskCancellationHandler {
            while case .string(let text)? = try? await socket.receive() {
                switch SocketPacket(text) {
                // The token travels in the first message, not in the URL, where proxies would log it.
                case .opened: try? await socket.send(.string("40" + String(decoding: auth, as: UTF8.self)))
                case .ping: try? await socket.send(.string("3"))
                case .connected: wasConnected = true
                case .event(let event): continuation.yield(event)
                case .refused: socket.cancel(with: .normalClosure, reason: nil)
                case .other: break
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
        return wasConnected
    }
}
