import SwiftUI

struct PaymentsHubView: View {
    @Environment(AppContainer.self) private var app

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                row("Send money", "To a person or your own account", "paperplane.fill", .sendMoney(nil)).accessibilityIdentifier("hubSendMoney")
                row("Request money", "Ask someone, or answer a request", "hand.raised.fill", .requests)
                row("Pay bills", "Electricity, mobile, internet and more", "bolt.fill", .bills)
                row("Savings goals", "Put money aside for something", "target", .goals)
                row("Beneficiaries", "People you pay often", "person.2.fill", .beneficiaries)
                row("Transactions", "Search and filter everything", "list.bullet.rectangle.fill", .transactions(accountID: nil, cardID: nil)).accessibilityIdentifier("hubTransactions")
            }
            .padding()
        }
        .novaScreen("Payments", large: true)
    }

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String, _ route: Route) -> some View {
        Button { app.coordinator.push(route) } label: {
            HStack(spacing: 14) {
                IconBadge(symbol: symbol, colour: Palette.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.novaHeadline)
                    Text(detail).font(.novaCaption).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText).accessibilityHidden(true)
            }
            .novaCard()
        }
        .buttonStyle(.plain)
    }
}

struct AccountPicker: View {
    let label: LocalizedStringKey
    let accounts: [BankAccount]
    @Binding var selection: String?

    var body: some View {
        FieldFrame(label: label) {
            Picker(label, selection: $selection) {
                ForEach(accounts) { Text(verbatim: "\($0.nickname) · \($0.available.formatted)").tag(Optional($0.id)) }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SendMoneyView: View {
    private let app: AppContainer
    @State private var model: SendMoneyModel

    init(app: AppContainer, prefill: TransferPrefill?) {
        self.app = app
        _model = State(initialValue: SendMoneyModel(dependencies: app.dependencies, revision: app.revision, activity: app.activity, prefill: prefill))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.isLoading {
                    SkeletonList(rows: 3)
                } else if let error = model.loadError {
                    ErrorStateView(message: error, retry: model.load)
                } else if model.accounts.isEmpty {
                    EmptyStateView(symbol: "building.columns", title: "No active account", message: "Open or unfreeze an account to send money.", actionTitle: "Accounts") { app.coordinator.push(.accounts) }
                } else {
                    form
                }
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .novaScreen("Send money")
        .task { await model.load() }
        .sheet(isPresented: Binding(get: { model.payment != nil }, set: { if !$0 { finish() } })) {
            if let payment = model.payment, let draft = payment.output?.amount ?? model.draft?.amount {
                PaymentConfirmationView(title: "Confirm transfer", amount: draft, lines: summary, flow: payment) { transaction in
                    PaymentSuccessView(title: "Money sent", transaction: transaction, app: app)
                }
            }
        }
    }

    @ViewBuilder private var form: some View {
        AccountPicker(label: "From", accounts: model.accounts, selection: $model.sourceID)
        if !model.isLocked {
            Picker("Send to", selection: $model.mode) {
                Text("Saved").tag(SendMoneyModel.Mode.beneficiary)
                Text("Account no.").tag(SendMoneyModel.Mode.accountNumber)
                Text("My accounts").tag(SendMoneyModel.Mode.ownAccount)
            }
            .pickerStyle(.segmented)
        }
        recipient
        AmountField(text: $model.amountText, error: model.amountError, isDisabled: model.isLocked)
        NovaTextField(label: "Remarks (optional)", text: $model.remarks, error: model.remarks.count > 140 ? String(localized: "Use up to 140 characters.") : nil, capitalisation: .sentences)
        if !app.network.isOnline { OfflineBanner(syncedAt: nil) }
        Button("Review") { model.review() }.buttonStyle(.novaPrimary).disabled(model.draft == nil).accessibilityIdentifier("reviewTransfer")
    }

    @ViewBuilder private var recipient: some View {
        switch model.mode {
        case .beneficiary:
            if model.beneficiaries.isEmpty {
                Text("You have no saved people yet.").foregroundStyle(Palette.secondaryText)
            }
            ForEach(model.beneficiaries) { person in
                Button { model.beneficiaryID = person.id } label: {
                    HStack(spacing: 12) {
                        BeneficiaryLabel(person: person)
                        Spacer()
                        Image(systemName: model.beneficiaryID == person.id ? "checkmark.circle.fill" : "circle").foregroundStyle(Palette.blue)
                    }
                    .novaCard(padding: 12)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.beneficiaryID == person.id ? .isSelected : [])
                .accessibilityIdentifier("beneficiary-\(person.name)")
            }
            Button("Add a person") { app.coordinator.push(.beneficiaries) }.frame(minHeight: Layout.minimumTarget)
        case .accountNumber:
            NovaTextField(label: "Account number", text: $model.accountNumber, error: model.lookupError, hint: "Starts with NOVA", capitalisation: .characters)
                .disabled(model.isLocked)
                .onSubmit { Task { await model.lookUp() } }
            if let holder = model.holder {
                Label("Account holder: \(holder.maskedName)", systemImage: "checkmark.seal.fill").font(.subheadline).foregroundStyle(Palette.emerald)
            } else {
                AsyncButton(title: "Check account", isBusy: model.isLookingUp) { await model.lookUp() }.buttonStyle(.novaSecondary).disabled(model.accountNumber.isEmpty)
            }
        case .ownAccount:
            let others = model.accounts.filter { $0.id != model.sourceID }
            if others.isEmpty {
                Text("You need a second active account for this.").foregroundStyle(Palette.secondaryText)
            } else {
                AccountPicker(label: "To", accounts: others, selection: $model.ownAccountID)
                    .task(id: model.sourceID) { if !others.contains(where: { $0.id == model.ownAccountID }) { model.ownAccountID = others.first?.id } }
            }
        }
    }

    private var summary: [PaymentConfirmationView<Transaction, PaymentSuccessView>.Line] {
        var lines: [PaymentConfirmationView<Transaction, PaymentSuccessView>.Line] = [
            .init(label: "To", value: model.recipientName ?? ""), .init(label: "From", value: model.source.map { "\($0.nickname) \($0.maskedNumber)" } ?? ""),
        ]
        if !model.remarks.isEmpty { lines.append(.init(label: "Remarks", value: model.remarks)) }
        return lines
    }

    private func finish() {
        let isDone = model.payment?.output != nil
        model.payment = nil
        if isDone { app.coordinator.popToRoot() }
    }
}

struct BeneficiaryLabel: View {
    let person: Beneficiary
    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: person.initials).font(.subheadline.bold()).foregroundStyle(Palette.blue).frame(width: 40, height: 40).background(Palette.field, in: .circle).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: person.displayName).font(.body.weight(.medium))
                Text(verbatim: person.accountNumber).font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct BeneficiariesView: View {
    @State private var model: BeneficiariesModel
    @State private var isAdding = false

    init(app: AppContainer) { _model = State(initialValue: BeneficiariesModel(transfers: app.dependencies.transfers)) }

    var body: some View {
        Group {
            if let people = model.state.value, !people.isEmpty {
                List {
                    ForEach(people) { person in
                        BeneficiaryLabel(person: person)
                            .swipeActions { Button("Remove", role: .destructive) { Task { await model.remove(person) } } }
                            .listRowBackground(Palette.surface)
                    }
                }
                .scrollContentBackground(.hidden)
            } else {
                ScrollView {
                    LoadableView(state: model.state, retry: model.load) { _ in
                        EmptyStateView(symbol: "person.2", title: "No saved people", message: "Add someone to pay them faster.", actionTitle: "Add a person") { isAdding = true }
                    }
                    .padding()
                }
            }
        }
        .novaScreen("Beneficiaries")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { isAdding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add a person") } }
        .task { await model.load() }
        .errorAlert(Binding(get: { isAdding ? nil : model.error }, set: { model.error = $0 }))
        .sheet(isPresented: $isAdding) {
            FormSheet(title: "Add a person") {
                NovaTextField(label: "Account number", text: $model.accountNumber, error: model.error, hint: "Starts with NOVA", capitalisation: .characters)
                NovaTextField(label: "Nickname (optional)", text: $model.nickname, capitalisation: .words)
                AsyncButton(title: "Save", isBusy: model.isSaving) { if await model.add() { isAdding = false } }.buttonStyle(.novaPrimary).disabled(!model.canAdd)
            }
        }
    }
}

struct MoneyRequestsView: View {
    private let app: AppContainer
    @State private var model: MoneyRequestsModel
    @State private var isAsking = false

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: MoneyRequestsModel(dependencies: app.dependencies))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { requests in
                LazyVStack(spacing: 12) {
                    if requests.isEmpty { EmptyStateView(symbol: "hand.raised", title: "No requests", message: "Requests you send and receive appear here.") }
                    ForEach(requests, content: row)
                    Button("Request money") { isAsking = true }.buttonStyle(.novaPrimary)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Money requests")
        .task(id: app.revision.value) { await model.load() }
        .errorAlert(Binding(get: { isAsking ? nil : model.error }, set: { model.error = $0 }))
        .sheet(isPresented: $isAsking) {
            FormSheet(title: "Request money") {
                NovaTextField(label: "Their account number", text: $model.payerNumber, error: model.error, hint: "Starts with NOVA", capitalisation: .characters)
                AccountPicker(label: "Receive into", accounts: model.accounts, selection: $model.accountID)
                AmountField(text: $model.amountText)
                NovaTextField(label: "Note (optional)", text: $model.note, capitalisation: .sentences)
                AsyncButton(title: "Send request", isBusy: model.isSending) {
                    if await model.send() {
                        isAsking = false
                        app.toast = String(localized: "Request sent.")
                    }
                }
                .buttonStyle(.novaPrimary).disabled(!model.canSend)
            }
        }
    }

    private func row(_ request: MoneyRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(request.isIncoming ? "\(request.counterparty) asked you" : "You asked \(request.counterparty)").font(.body.weight(.medium))
                Spacer()
                Text(verbatim: request.amount.formatted).font(.novaAmount)
            }
            if let note = request.note { Text(verbatim: note).font(.subheadline).foregroundStyle(Palette.secondaryText) }
            if request.isIncoming, request.status == .pending {
                HStack(spacing: 12) {
                    AsyncButton(title: "Decline") { await model.decline(request) }.buttonStyle(.novaSecondary)
                    Button("Pay") {
                        app.coordinator.push(.sendMoney(TransferPrefill(accountNumber: request.accountNumber, recipientName: request.counterparty, amount: request.amount, note: request.note, moneyRequestID: request.id)))
                    }
                    .buttonStyle(.novaPrimary)
                }
            } else {
                Text(LocalizedStringKey(request.status.rawValue.capitalized)).font(.caption.weight(.semibold)).foregroundStyle(Palette.secondaryText)
            }
        }
        .novaCard()
    }
}
