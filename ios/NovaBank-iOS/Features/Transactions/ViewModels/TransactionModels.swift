import Foundation
import Observation

@MainActor
@Observable
final class TransactionListModel {
    struct Day: Identifiable, Equatable {
        let date: Date
        let items: [Transaction]
        var id: Date { date }
    }

    var filter: TransactionFilter
    private(set) var state = Loadable<[Transaction]>.loading
    private(set) var isLoadingMore = false
    /// Set when the list comes from this device because the server could not be reached.
    private(set) var cachedAt: Date?
    private var nextCursor: String?
    private var generation = 0
    private let transactions: any TransactionRepository

    init(transactions: any TransactionRepository, filter: TransactionFilter = TransactionFilter()) {
        self.transactions = transactions
        self.filter = filter
    }

    var days: [Day] {
        let calendar = Calendar.current
        return Dictionary(grouping: state.value ?? []) { calendar.startOfDay(for: $0.createdAt) }
            .map { Day(date: $0.key, items: $0.value) }
            .sorted { $0.date > $1.date }
    }

    func load() async {
        generation += 1
        let (current, filter) = (generation, filter)
        do {
            let page = try await transactions.transactions(filter: filter, cursor: nil)
            // A slower, older request must not overwrite a newer filter's results.
            guard current == generation else { return }
            nextCursor = page.nextCursor
            cachedAt = nil
            state = .loaded(page.items)
        } catch {
            guard current == generation, !error.isCancellation else { return }
            if filter == TransactionFilter(), let cached = await transactions.cachedTransactions() {
                state = .loaded(cached.value)
                cachedAt = cached.syncedAt
                nextCursor = nil
            } else {
                state = .failed(error.userMessage)
            }
        }
    }

    /// Called when a row appears. Loads the next page near the end of the list.
    func loadMoreIfNeeded(after item: Transaction) async {
        guard let items = state.value, let cursor = nextCursor, !isLoadingMore, items.suffix(5).contains(item) else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let current = generation
        guard let page = try? await transactions.transactions(filter: filter, cursor: cursor), current == generation else { return }
        let known = Set(items.map(\.id))
        state = .loaded(items + page.items.filter { !known.contains($0.id) })
        nextCursor = page.nextCursor
    }
}

@MainActor
@Observable
final class TransactionDetailModel {
    private(set) var state: Loadable<Transaction>
    private(set) var isDownloading = false
    var receipt: URL?
    var error: String?
    private let id: String
    private let transactions: any TransactionRepository

    init(id: String, transactions: any TransactionRepository, preview: Transaction? = nil) {
        self.id = id
        self.transactions = transactions
        state = preview.map(Loadable.loaded) ?? .loading
    }

    func load() async { state.finish(await capture { try await transactions.transaction(id: id) }) }

    func downloadReceipt() async {
        guard !isDownloading else { return }
        isDownloading = true
        defer { isDownloading = false }
        do { receipt = try await transactions.receiptPDF(id: id) } catch { if !error.isCancellation { self.error = error.userMessage } }
    }
}
