import Foundation

struct CacheEntry: Sendable, Equatable { let data: Data; let savedAt: Date }

/// Read-only copies of server data for offline viewing. Never a source for payments.
protocol CacheStore: Sendable {
    func load(_ key: String) async -> CacheEntry?
    func save(_ data: Data, for key: String) async
    func removeAll() async
}

actor InMemoryCacheStore: CacheStore {
    private var entries: [String: CacheEntry] = [:]
    func load(_ key: String) -> CacheEntry? { entries[key] }
    func save(_ data: Data, for key: String) { entries[key] = CacheEntry(data: data, savedAt: .now) }
    func removeAll() { entries = [:] }
}
