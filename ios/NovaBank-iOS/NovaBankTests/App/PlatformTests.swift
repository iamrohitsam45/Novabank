import Foundation
import SwiftData
import XCTest
@testable import NovaBank

/// Parts that need Apple frameworks. Everything else is tested in NovaBankTests/Core.
final class PlatformTests: XCTestCase {
    func testPBKDF2IsDeterministicAndSalted() throws {
        let hasher = PBKDF2Hasher(rounds: 1_000)
        let first = try hasher.hash(pin: "246810", salt: Data("salt-a".utf8))
        XCTAssertEqual(first, try hasher.hash(pin: "246810", salt: Data("salt-a".utf8)))
        XCTAssertNotEqual(first, try hasher.hash(pin: "246810", salt: Data("salt-b".utf8)))
        XCTAssertNotEqual(first, try hasher.hash(pin: "246811", salt: Data("salt-a".utf8)))
        XCTAssertEqual(first.count, 32)
    }

    func testKeychainRoundTrip() throws {
        let store = KeychainStore()
        try store.set(Data("one".utf8), for: .cacheKey)
        try store.set(Data("two".utf8), for: .cacheKey)
        XCTAssertEqual(try store.data(for: .cacheKey), Data("two".utf8))
        try store.remove(.cacheKey)
        XCTAssertNil(try store.data(for: .cacheKey))
    }

    func testCacheIsUnreadableAfterItsKeyIsDeleted() async throws {
        let secrets = InMemorySecureStore()
        let cache = try await SwiftDataCache.make(store: secrets)
        await cache.save(Data("balance".utf8), for: "test")
        let entry = await cache.load("test")
        XCTAssertEqual(entry?.data, Data("balance".utf8))
        secrets.remove(.cacheKey)
        let unreadable = await cache.load("test")
        XCTAssertNil(unreadable)
        await cache.removeAll()
    }

    @MainActor
    func testLinksWaitUntilTheAppIsUnlocked() {
        let coordinator = AppCoordinator()
        coordinator.open(.goals, isUnlocked: false)
        XCTAssertEqual(coordinator.tab, .home)
        coordinator.followPending()
        XCTAssertEqual(coordinator.tab, .payments)
        XCTAssertEqual(coordinator.paths[.payments], [.goals])
        coordinator.reset()
        coordinator.followPending()
        XCTAssertEqual(coordinator.tab, .home)
    }
}
