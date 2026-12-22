import Foundation

/// Typed access to the encrypted cache. Stores DTOs, so cached and live data share one mapper.
struct OfflineCache: Sendable {
    enum Key: String { case dashboard, transactions }
    let store: any CacheStore

    func save(_ value: some Encodable, for key: Key) async {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        await store.save(data, for: key.rawValue)
    }

    func load<Value: Decodable>(_ type: Value.Type, for key: Key) async -> (value: Value, savedAt: Date)? {
        guard let entry = await store.load(key.rawValue), let value = try? APIClient.decoder.decode(type, from: entry.data) else { return nil }
        return (value, entry.savedAt)
    }

    func clear() async { await store.removeAll() }
}

/// PDFs are written with complete file protection and removed on sign-out and at launch.
struct DocumentStore: Sendable {
    private var folder: URL { FileManager.default.temporaryDirectory.appending(path: "NovaBankDocuments") }

    func write(_ data: Data, name: String) throws -> URL {
        guard data.starts(with: Data("%PDF-".utf8)) else { throw AppError.invalidResponse }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: name)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
            return url
        } catch {
            throw AppError.storage
        }
    }

    func clear() { try? FileManager.default.removeItem(at: folder) }
}
