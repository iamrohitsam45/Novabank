import SwiftUI

struct AccountsView: View {
    private let app: AppContainer
    @State private var model: AccountsModel
    @State private var isCreating = false

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: AccountsModel(accounts: app.dependencies.accounts, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { accounts in
                LazyVStack(spacing: 12) {
                    ForEach(accounts) { account in
                        Button { app.coordinator.push(.account(id: account.id)) } label: { AccountRow(account: account, isHidden: app.preferences.hideBalances).novaCard() }.buttonStyle(.plain)
                    }
                    if accounts.isEmpty { EmptyStateView(symbol: "building.columns", title: "No accounts yet", message: "Open a simulated savings or current account.") }
                    Button("Open an account") { isCreating = true }.buttonStyle(.novaSecondary).padding(.top, 8)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Accounts")
        .task(id: app.revision.value) { await model.load() }
        .sheet(isPresented: $isCreating) {
            FormSheet(title: "Open an account") {
                Picker("Account type", selection: $model.newKind) {
                    ForEach(BankAccount.Kind.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                .pickerStyle(.segmented)
                NovaTextField(label: "Nickname", text: $model.newNickname, error: model.createError, hint: "For example: Rainy day", capitalisation: .sentences)
                AsyncButton(title: "Open account", isBusy: model.isCreating) {
                    if await model.create() {
                        isCreating = false
                        app.toast = String(localized: "Your account is open.")
                    }
                }
                .buttonStyle(.novaPrimary).disabled(!model.canCreate)
            }
        }
    }
}

/// Standard sheet: scrolls with large text, has a Cancel button, sized to its content where possible.
struct FormSheet<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding() }
                .scrollDismissesKeyboard(.interactively)
                .novaScreen(title)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct AccountDetailView: View {
    private let app: AppContainer
    private let id: String
    @State private var model: AccountDetailModel
    @State private var isEditing = false
    @State private var isConfirmingClose = false
    @State private var nickname = ""
    @State private var limitText = ""
    @State private var month = MonthLabel.recent(1).first ?? ""

    init(id: String, app: AppContainer) {
        self.id = id
        self.app = app
        _model = State(initialValue: AccountDetailModel(id: id, accounts: app.dependencies.accounts, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { account in
                VStack(spacing: Layout.spacing) {
                    balances(account)
                    details(account)
                    statement
                    Button("Transaction history") { app.coordinator.push(.transactions(accountID: id, cardID: nil)) }.buttonStyle(.novaSecondary)
                    controls(account)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Account details")
        .task(id: app.revision.value) { await model.load() }
        .errorAlert($model.error)
        .sheet(item: $model.document) { DocumentSheet(url: $0) }
        .sheet(isPresented: $isEditing) { editor }
        .confirmationDialog("Close this account?", isPresented: $isConfirmingClose, titleVisibility: .visible) {
            Button("Close account", role: .destructive) { Task { if await model.close() { app.coordinator.pop() } } }
        } message: {
            Text("The balance must be zero. A closed account cannot be reopened.")
        }
    }

    private func balances(_ account: BankAccount) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: account.nickname).font(.novaTitle)
                Spacer()
                if account.status == .frozen { Label("Frozen", systemImage: "snowflake").font(.caption.weight(.semibold)).foregroundStyle(Palette.warning) }
            }
            Text("Available balance").font(.subheadline).foregroundStyle(Palette.secondaryText)
            AmountText(amount: account.available, isHidden: app.preferences.hideBalances).font(.novaBalance).minimumScaleFactor(0.6).lineLimit(1)
            if !app.preferences.hideBalances {
                InfoRow(label: "Ledger balance", value: account.ledger.formatted)
                if account.held > .zero { InfoRow(label: "Held for pending transfers", value: account.held.formatted) }
            }
        }
        .novaCard()
    }

    private func details(_ account: BankAccount) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            InfoRow(label: "Account number", value: account.accountNumber)
            InfoRow(label: "Type", value: account.kind.title)
            InfoRow(label: "Daily transfer limit", value: account.dailyTransferLimit.formatted)
            HStack(spacing: 12) {
                Button("Copy number") {
                    // Leaves the clipboard after a minute and does not sync to other devices.
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: account.accountNumber]], options: [.localOnly: true, .expirationDate: Date.now + 60])
                    app.toast = String(localized: "Copied for one minute.")
                }
                .buttonStyle(.novaSecondary)
                // The number and type are enough to receive money. Balances are never shared.
                ShareLink(item: "NovaBank demo account (simulated)\n\(account.kind.title): \(account.accountNumber)") { Text("Share") }.buttonStyle(.novaSecondary)
            }
        }
        .novaCard()
    }

    private var statement: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Monthly statement").font(.novaHeadline)
            Picker("Month", selection: $month) {
                ForEach(MonthLabel.recent(12), id: \.self) { Text(verbatim: MonthLabel.long($0)).tag($0) }
            }
            AsyncButton(title: "Open PDF statement", isBusy: model.isBusy) { await model.openStatement(month: month) }.buttonStyle(.novaSecondary)
        }
        .novaCard()
    }

    private func controls(_ account: BankAccount) -> some View {
        VStack(spacing: 12) {
            Button("Edit name and limit") {
                nickname = account.nickname
                limitText = account.dailyTransferLimit.editable
                isEditing = true
            }
            .buttonStyle(.novaSecondary)
            AsyncButton(title: account.status == .active ? "Freeze account" : "Unfreeze account") { await model.toggleFrozen() }.buttonStyle(.novaSecondary)
            Button("Close account") { isConfirmingClose = true }.buttonStyle(.novaDestructive)
        }
    }

    private var editor: some View {
        FormSheet(title: "Edit account") {
            NovaTextField(label: "Nickname", text: $nickname, capitalisation: .sentences)
            AmountField(text: $limitText)
            Text("Daily limit for transfers to other people, up to ₹10,00,000.").font(.novaCaption).foregroundStyle(Palette.secondaryText)
            AsyncButton(title: "Save") {
                let name = nickname.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, name != model.state.value?.nickname { await model.rename(name) }
                if case .success(let limit) = AmountValidator.validate(limitText), limit != model.state.value?.dailyTransferLimit { await model.setDailyLimit(limit) }
                isEditing = false
            }
            .buttonStyle(.novaPrimary)
        }
    }
}
