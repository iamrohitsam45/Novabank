import Network
import Observation

@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    func run() async {
        // One monitor serves one run; the app starts this once from its root view.
        for await path in monitor { isOnline = path.status == .satisfied }
    }
}
