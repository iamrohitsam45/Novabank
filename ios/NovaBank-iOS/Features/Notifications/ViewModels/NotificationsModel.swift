import Foundation
import Observation

@MainActor
@Observable
final class NotificationsModel {
    private(set) var state = Loadable<[AppNotification]>.loading
    private(set) var unreadCount = 0
    private var nextCursor: String?
    private var isLoadingMore = false
    private let notifications: any NotificationRepository
    private let revision: DataRevision

    init(notifications: any NotificationRepository, revision: DataRevision) {
        self.notifications = notifications
        self.revision = revision
    }

    func load() async {
        let result = await capture { try await notifications.feed(cursor: nil) }
        if case .success(let feed) = result {
            nextCursor = feed.page.nextCursor
            unreadCount = feed.unreadCount
        }
        state.finish(result.map(\.page.items))
    }

    func loadMoreIfNeeded(after item: AppNotification) async {
        guard let items = state.value, item == items.last, let cursor = nextCursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let feed = try? await notifications.feed(cursor: cursor) else { return }
        state = .loaded(items + feed.page.items)
        nextCursor = feed.page.nextCursor
    }

    /// Updates the row at once and puts it back if the server disagrees.
    func markRead(_ item: AppNotification) async {
        guard !item.isRead else { return }
        set(item.id, isRead: true)
        do {
            try await notifications.markRead(id: item.id)
            revision.bump()
        } catch {
            set(item.id, isRead: false)
        }
    }

    func markAllRead() async {
        guard (try? await notifications.markAllRead()) != nil else { return }
        revision.bump()
        await load()
    }

    private func set(_ id: String, isRead: Bool) {
        state = .loaded((state.value ?? []).map { item in
            var item = item
            if item.id == id { item.isRead = isRead }
            return item
        })
        unreadCount = max(0, unreadCount + (isRead ? -1 : 1))
    }
}
