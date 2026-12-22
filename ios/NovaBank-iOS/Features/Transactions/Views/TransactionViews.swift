import SwiftUI

struct TransactionListView: View {
    private let app: AppContainer
    @State private var model: TransactionListModel
    @State private var isFiltering = false

    init(app: AppContainer, accountID: String?, cardID: String?) {
        self.app = app
        _model = State(initialValue: TransactionListModel(transactions: app.dependencies.transactions, filter: TransactionFilter(accountID: accountID, cardID: cardID)))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { items in
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let cachedAt = model.cachedAt { OfflineBanner(syncedAt: cachedAt) }
                    if items.isEmpty { EmptyStateView(symbol: "magnifyingglass", title: "Nothing found", message: "Try a different search or fewer filters.") }
                    ForEach(model.days) { day in
                        Text(day.date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.secondaryText)
                            .padding(.top, 14).accessibilityAddTraits(.isHeader)
                        ForEach(day.items) { transaction in
                            Button { app.coordinator.push(.transaction(id: transaction.id)) } label: { TransactionRow(transaction: transaction, isHidden: app.preferences.hideBalances) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("transactionRow")
                                .task { await model.loadMoreIfNeeded(after: transaction) }
                        }
                    }
                    if model.isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding() }
                }
            }
            .padding(.horizontal)
        }
        .searchable(text: $model.filter.search, prompt: "Name or reference")
        .refreshable { await model.load() }
        .novaScreen("Transactions")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isFiltering = true } label: { Image(systemName: model.filter.activeCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
                    .accessibilityLabel("Filters").accessibilityValue("\(model.filter.activeCount) active").accessibilityIdentifier("filters")
            }
        }
        .task(id: Trigger(filter: model.filter, revision: app.revision.value)) {
            // Waits for a pause in typing. A new keystroke cancels this task.
            if !model.filter.search.isEmpty { guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return } }
            await model.load()
        }
        .sheet(isPresented: $isFiltering) { FilterSheet(filter: $model.filter) }
    }

    private struct Trigger: Equatable { let filter: TransactionFilter; let revision: Int }
}

private struct FilterSheet: View {
    @Binding var filter: TransactionFilter
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TransactionFilter
    @State private var usesDates: Bool

    init(filter: Binding<TransactionFilter>) {
        _filter = filter
        _draft = State(initialValue: filter.wrappedValue)
        _usesDates = State(initialValue: filter.wrappedValue.from != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Direction", selection: $draft.direction) {
                    Text("All").tag(Transaction.Direction?.none)
                    Text("Money in").tag(Transaction.Direction?.some(.credit))
                    Text("Money out").tag(Transaction.Direction?.some(.debit))
                }
                Picker("Category", selection: $draft.category) {
                    Text("All").tag(TransactionCategory?.none)
                    ForEach(TransactionCategory.allCases) { Text(LocalizedStringKey($0.title)).tag(Optional($0)) }
                }
                .accessibilityIdentifier("categoryPicker")
                Picker("Status", selection: $draft.status) {
                    Text("All").tag(Transaction.Status?.none)
                    ForEach(Transaction.Status.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag(Optional($0)) }
                }
                Section {
                    Toggle("Choose dates", isOn: $usesDates.animation())
                    if usesDates {
                        DatePicker("From", selection: date(\.from, fallback: Date.now - 30 * 86_400), in: ...Date.now, displayedComponents: .date)
                        DatePicker("To", selection: date(\.to, fallback: .now), in: (draft.from ?? .distantPast)...Date.now, displayedComponents: .date)
                    }
                }
                Button("Clear filters", role: .destructive) {
                    draft = TransactionFilter(accountID: filter.accountID, cardID: filter.cardID, search: filter.search)
                    usesDates = false
                }
            }
            .novaScreen("Filters")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        draft.from = usesDates ? draft.from ?? Date.now - 30 * 86_400 : nil
                        draft.to = usesDates ? draft.to ?? .now : nil
                        filter = draft
                        dismiss()
                    }
                    .accessibilityIdentifier("applyFilters")
                }
            }
        }
    }

    private func date(_ path: WritableKeyPath<TransactionFilter, Date?>, fallback: Date) -> Binding<Date> {
        Binding { draft[keyPath: path] ?? fallback } set: { draft[keyPath: path] = $0 }
    }
}

struct TransactionDetailView: View {
    private let app: AppContainer
    @State private var model: TransactionDetailModel

    init(id: String, app: AppContainer) {
        self.app = app
        _model = State(initialValue: TransactionDetailModel(id: id, transactions: app.dependencies.transactions))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { transaction in
                VStack(spacing: Layout.spacing) {
                    VStack(spacing: 10) {
                        IconBadge(symbol: transaction.category.symbol, colour: transaction.category.colour)
                        Text(verbatim: transaction.signedAmount).font(.novaBalance).minimumScaleFactor(0.6).lineLimit(1).privacySensitive().accessibilityLabel(Text(verbatim: transaction.accessibilityText))
                        Text(verbatim: transaction.displayTitle).font(.novaHeadline).multilineTextAlignment(.center)
                        StatusTag(status: transaction.status)
                    }
                    .frame(maxWidth: .infinity)
                    .novaCard()
                    VStack(spacing: 12) {
                        InfoRow(label: "Reference", value: transaction.reference)
                        InfoRow(label: "Date", value: transaction.createdAt.formatted(date: .long, time: .shortened))
                        InfoRow(label: "Category", value: transaction.category.title)
                        if let name = transaction.counterparty { InfoRow(label: transaction.direction == .credit ? "From" : "To", value: name) }
                        if let remarks = transaction.remarks, !remarks.isEmpty { InfoRow(label: "Remarks", value: remarks) }
                    }
                    .novaCard()
                    if transaction.status == .failed { Text("This payment was not completed. No money has moved.").font(.subheadline).foregroundStyle(Palette.danger) }
                    AsyncButton(title: "Open receipt", isBusy: model.isDownloading) { await model.downloadReceipt() }.buttonStyle(.novaSecondary)
                }
            }
            .padding()
        }
        .novaScreen("Transaction")
        .task(id: app.revision.value) { await model.load() }
        .errorAlert($model.error)
        .sheet(item: $model.receipt) { DocumentSheet(url: $0) }
    }
}
