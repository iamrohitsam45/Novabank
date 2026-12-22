import CryptoKit
import Foundation
import SwiftData

@Model
final class CachedPayload {
    @Attribute(.unique) var key: String
    var sealed: Data
    var savedAt: Date
    init(key: String, sealed: Data, savedAt: Date) {
        self.key = key
        self.sealed = sealed
        self.savedAt = savedAt
    }
}

/// SwiftData storage whose payloads are sealed with AES-GCM. The key is in the Keychain, so a
/// copied database file is unreadable, and deleting the key on sign-out destroys the content.
@ModelActor
actor SwiftDataCache: CacheStore {
    private var store: (any SecureStore)?

    static func make(store: any SecureStore) async throws -> SwiftDataCache {
        // Private to the app: not in the widget's shared container, and never in iCloud.
        let configuration = ModelConfiguration("NovaBankCache", groupContainer: .none, cloudKitDatabase: .none)
        let cache = SwiftDataCache(modelContainer: try ModelContainer(for: CachedPayload.self, configurations: configuration))
        await cache.use(store)
        return cache
    }

    private func use(_ store: any SecureStore) { self.store = store }

    private func encryptionKey() throws -> SymmetricKey {
        guard let store else { throw AppError.storage }
        if let data = try store.data(for: .cacheKey) { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        try store.set(key.withUnsafeBytes { Data($0) }, for: .cacheKey)
        return key
    }

    private func row(_ key: String) -> CachedPayload? {
        try? modelContext.fetch(FetchDescriptor<CachedPayload>(predicate: #Predicate { $0.key == key })).first
    }

    func load(_ key: String) -> CacheEntry? {
        guard let row = row(key), let box = try? AES.GCM.SealedBox(combined: row.sealed),
              let encryptionKey = try? encryptionKey(), let data = try? AES.GCM.open(box, using: encryptionKey)
        else { return nil }
        return CacheEntry(data: data, savedAt: row.savedAt)
    }

    /// Best effort: a failed cache write must never break a successful request.
    func save(_ data: Data, for key: String) {
        guard let encryptionKey = try? encryptionKey(), let sealed = try? AES.GCM.seal(data, using: encryptionKey).combined else { return }
        if let row = row(key) {
            row.sealed = sealed
            row.savedAt = .now
        } else {
            modelContext.insert(CachedPayload(key: key, sealed: sealed, savedAt: .now))
        }
        try? modelContext.save()
    }

    func removeAll() {
        try? store?.remove(.cacheKey)
        try? modelContext.delete(model: CachedPayload.self)
        try? modelContext.save()
    }
}
