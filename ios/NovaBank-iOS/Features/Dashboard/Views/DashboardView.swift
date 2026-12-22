import SwiftUI

struct DashboardView: View {
    private let app: AppContainer
    @State private var model: DashboardModel

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: DashboardModel(accounts: app.dependencies.accounts) { synced in
            if !synced.isFromCache { Task { await app.updateWidgets(from: synced.value) } }
        })
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { synced in
                LazyVStack(spacing: Layout.spacing) {
                    if synced.isFromCache || !app.network.isOnline { OfflineBanner(syncedAt: synced.syncedAt) }
                    BalanceHeader(dashboard: synced.value, isHidden: hidesBalances, toggle: toggleBalances)
                    QuickActions()
                    MonthSummary(dashboard: synced.value, isHidden: hidesBalances)
                    AccountsSection(accounts: synced.value.accounts, isHidden: hidesBalances)
                    if let card = synced.value.card {
                        Button { app.coordinator.tab = .cards } label: { BankCardView(card: card) }.buttonStyle(.plain).accessibilityHint("Opens card controls")
                    }
                    SpendingSection(categories: synced.value.topCategories, isHidden: hidesBalances)
                    RecentSection(transactions: synced.value.recentTransactions, isHidden: hidesBalances)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Home")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let unread = model.state.value?.value.unreadCount ?? 0
                Button { app.coordinator.push(.notifications) } label: {
                    Image(systemName: unread > 0 ? "bell.badge.fill" : "bell").symbolRenderingMode(.multicolor)
                }
                .accessibilityLabel("Notifications")
                .accessibilityValue(unread > 0 ? Text("\(unread) unread") : Text("None unread"))
            }
        }
        // Reloads after payments, socket events and reconnecting.
        .task(id: "\(app.revision.value)-\(app.network.isOnline)") { await model.load() }
    }

    private var hidesBalances: Bool { app.preferences.hideBalances }

    private func toggleBalances() {
        app.preferences.hideBalances.toggle()
        let hide = app.preferences.hideBalances
        Task { _ = try? await app.dependencies.profile.update(ProfileChanges(hideBalances: hide)) }
    }
}

private struct BalanceHeader: View {
    let dashboard: Dashboard
    let isHidden: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hello, \(dashboard.firstName)").font(.novaHeadline).accessibilityIdentifier("greeting")
                    Text("Total available balance").font(.subheadline).opacity(0.8)
                }
                Spacer()
                Button(action: toggle) {
                    Image(systemName: isHidden ? "eye" : "eye.slash").frame(width: Layout.minimumTarget, height: Layout.minimumTarget)
                }
                .accessibilityLabel(isHidden ? "Show balances" : "Hide balances")
                .accessibilityIdentifier("toggleBalance")
            }
            AmountText(amount: dashboard.totalAvailable, isHidden: isHidden).font(.novaBalance).minimumScaleFactor(0.6).lineLimit(1).accessibilityIdentifier("totalBalance")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { parts }
                VStack(alignment: .leading, spacing: 10) { parts }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.hero, in: .rect(cornerRadius: 22))
        .sensoryFeedback(.selection, trigger: isHidden)
    }

    @ViewBuilder private var parts: some View {
        part("Savings", dashboard.savings)
        part("Current", dashboard.current)
    }

    private func part(_ title: LocalizedStringKey, _ amount: Money) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).opacity(0.8)
            AmountText(amount: amount, isHidden: isHidden).font(.novaAmount)
        }
        .accessibilityElement(children: .combine)
    }
}

struct QuickActions: View {
    @Environment(AppContainer.self) private var app

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
            action("Send money", "paperplane.fill") { push(.sendMoney(nil)) }.accessibilityIdentifier("sendMoney")
            action("Request money", "hand.raised.fill") { push(.requests) }
            action("Beneficiaries", "person.badge.plus") { push(.beneficiaries) }
            action("Statements", "doc.text.fill") { push(.accounts) }
            action("Pay bills", "bolt.fill") { push(.bills) }
            action("Manage cards", "creditcard.fill") { app.coordinator.tab = .cards }
        }
    }

    private func push(_ route: Route) { app.coordinator.push(route) }

    private func action(_ title: LocalizedStringKey, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Palette.blue)
                Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(Palette.surface, in: .rect(cornerRadius: Layout.radius))
        }
        .buttonStyle(.plain)
    }
}

private struct MonthSummary: View {
    let dashboard: Dashboard
    let isHidden: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { tiles }
            VStack(spacing: 12) { tiles }
        }
    }
    @ViewBuilder private var tiles: some View {
        tile("Income this month", dashboard.income, "arrow.down.left", Palette.emerald)
        tile("Spent this month", dashboard.expenses, "arrow.up.right", Palette.blue)
    }
    private func tile(_ title: LocalizedStringKey, _ amount: Money, _ symbol: String, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(colour)
            AmountText(amount: amount, isHidden: isHidden).font(.novaAmount)
        }
        .novaCard()
        .accessibilityElement(children: .combine)
    }
}

struct SectionHeader: View {
    let title: LocalizedStringKey
    var actionTitle: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        HStack {
            Text(title).font(.novaHeadline).accessibilityAddTraits(.isHeader)
            Spacer()
            if let actionTitle { Button(actionTitle, action: action).font(.subheadline).frame(minHeight: Layout.minimumTarget) }
        }
    }
}

private struct AccountsSection: View {
    @Environment(AppContainer.self) private var app
    let accounts: [BankAccount]
    let isHidden: Bool

    var body: some View {
        VStack(spacing: 10) {
            SectionHeader(title: "Accounts", actionTitle: "See all") { app.coordinator.push(.accounts) }
            if accounts.isEmpty {
                EmptyStateView(symbol: "building.columns", title: "No accounts yet", message: "Open a simulated account to get started.", actionTitle: "Open an account") { app.coordinator.push(.accounts) }
            }
            ForEach(accounts) { account in
                Button { app.coordinator.push(.account(id: account.id)) } label: { AccountRow(account: account, isHidden: isHidden) }.buttonStyle(.plain)
            }
        }
        .novaCard()
    }
}

private struct SpendingSection: View {
    @Environment(AppContainer.self) private var app
    let categories: [CategorySpending]
    let isHidden: Bool

    var body: some View {
        if !categories.isEmpty {
            VStack(spacing: 12) {
                SectionHeader(title: "Where your money goes", actionTitle: "Details") { app.coordinator.tab = .analytics }
                ForEach(categories) { item in
                    VStack(spacing: 6) {
                        HStack {
                            Label(LocalizedStringKey(item.category.title), systemImage: item.category.symbol).font(.subheadline)
                            Spacer()
                            AmountText(amount: item.amount, isHidden: isHidden).font(.subheadline.monospacedDigit())
                        }
                        ProgressBar(fraction: Double(item.percentage) / 100, colour: item.category.colour)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(item.percentage) percent of spending")
                }
            }
            .novaCard()
        }
    }
}

private struct RecentSection: View {
    @Environment(AppContainer.self) private var app
    let transactions: [Transaction]
    let isHidden: Bool

    var body: some View {
        VStack(spacing: 4) {
            SectionHeader(title: "Recent transactions", actionTitle: "See all") { app.coordinator.push(.transactions(accountID: nil, cardID: nil)) }
            if transactions.isEmpty { Text("Your transactions will appear here.").font(.subheadline).foregroundStyle(Palette.secondaryText).padding(.vertical, 12) }
            ForEach(transactions) { transaction in
                Button { app.coordinator.push(.transaction(id: transaction.id)) } label: { TransactionRow(transaction: transaction, isHidden: isHidden) }.buttonStyle(.plain)
            }
        }
        .novaCard()
    }
}
