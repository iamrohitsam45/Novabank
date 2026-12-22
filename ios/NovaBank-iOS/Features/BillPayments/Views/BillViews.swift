import SwiftUI

struct BillsView: View {
    private struct Selection: Identifiable {
        let category: BillerCategory
        let saved: SavedBiller?
        var id: String { saved?.id ?? category.rawValue }
    }

    private let app: AppContainer
    @State private var model: BillsModel
    @State private var selection: Selection?

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: BillsModel(dependencies: app.dependencies, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.spacing) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                    ForEach(BillerCategory.allCases) { category in
                        Button { selection = Selection(category: category, saved: nil) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: category.symbol).font(.title2).foregroundStyle(Palette.blue)
                                Text(LocalizedStringKey(category.title)).font(.caption.weight(.medium)).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .background(Palette.surface, in: .rect(cornerRadius: Layout.radius))
                        }
                        .buttonStyle(.plain)
                    }
                }
                SectionHeader(title: "Saved billers")
                LoadableView(state: model.saved, retry: model.load) { billers in
                    VStack(spacing: 12) {
                        if billers.isEmpty { Text("Save a biller when you pay to get reminders.").font(.subheadline).foregroundStyle(Palette.secondaryText) }
                        ForEach(billers, content: savedRow)
                    }
                }
                SectionHeader(title: "Payment history")
                LoadableView(state: model.history, retry: model.load) { records in
                    LazyVStack(spacing: 4) {
                        if records.isEmpty { Text("Paid bills appear here, with receipts.").font(.subheadline).foregroundStyle(Palette.secondaryText) }
                        ForEach(records) { record in
                            Button { app.coordinator.push(.transaction(id: record.transaction.id)) } label: { TransactionRow(transaction: record.transaction, isHidden: app.preferences.hideBalances) }.buttonStyle(.plain)
                        }
                    }
                }
                Text("All billers are simulated. No real bill is paid.").font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Bills")
        .task(id: app.revision.value) {
            await model.load()
            await LocalNotifications.scheduleReminders(for: model.upcoming)
        }
        .errorAlert($model.error)
        .sheet(item: $selection, onDismiss: { Task { await model.load() } }) { PayBillSheet(app: app, bills: model, category: $0.category, saved: $0.saved) }
    }

    private func savedRow(_ saved: SavedBiller) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: saved.biller.category.symbol, colour: Palette.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: saved.nickname).font(.body.weight(.medium))
                if let due = saved.nextDueDate.flatMap({ APIClient.parseDate($0 + "T00:00:00Z") }) {
                    Text("Due \(due.formatted(date: .abbreviated, time: .omitted))").font(.novaCaption).foregroundStyle(Palette.warning)
                } else {
                    Text(verbatim: saved.biller.name).font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
            }
            Spacer()
            Button("Pay") { selection = Selection(category: saved.biller.category, saved: saved) }.buttonStyle(.borderedProminent).accessibilityLabel("Pay \(saved.nickname)")
        }
        .novaCard()
        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { Task { await model.remove(saved) } } }
        .accessibilityAction(named: "Remove") { Task { await model.remove(saved) } }
    }
}

private struct PayBillSheet: View {
    let app: AppContainer
    let bills: BillsModel
    @State private var model: PayBillModel
    @State private var flow: PaymentFlow<Transaction>?

    init(app: AppContainer, bills: BillsModel, category: BillerCategory, saved: SavedBiller?) {
        self.app = app
        self.bills = bills
        _model = State(initialValue: PayBillModel(category: category, savedBiller: saved, bills: app.dependencies.bills))
    }

    private var available: Money? { bills.accounts.first { $0.id == model.accountID }?.available }
    private var draft: BillDraft? { model.draft(available: available) }
    private var amountError: String? { if !model.amountText.isEmpty, case .failure(let problem) = model.amount(available: available) { problem.message } else { nil } }

    var body: some View {
        if let flow, let amount = try? model.amount(available: nil).get() {
            PaymentConfirmationView(title: "Confirm payment", amount: amount, lines: [.init(label: "Biller", value: model.biller?.name ?? ""), .init(label: "Consumer number", value: model.consumerNumber)], flow: flow) { transaction in
                VStack {
                    PaymentSuccessView(title: "Bill paid", transaction: transaction, app: app)
                    if let error = model.saveError { Text(verbatim: error).font(.novaCaption).foregroundStyle(Palette.warning) }
                }
                .task { await model.saveBillerIfWanted() }
            }
        } else {
            FormSheet(title: LocalizedStringKey(model.category.title)) {
                if let saved = model.savedBiller {
                    InfoRow(label: "Biller", value: saved.biller.name).novaCard()
                } else {
                    LoadableView(state: model.billers, retry: model.load) { billers in
                        Picker("Biller", selection: $model.billerID) { ForEach(billers) { Text(verbatim: $0.name).tag(Optional($0.id)) } }
                    }
                }
                NovaTextField(label: "Consumer number", text: $model.consumerNumber, error: model.consumerNumber.isEmpty || model.isConsumerNumberValid ? nil : String(localized: "Use 4 to 24 letters, digits or dashes."), hint: "Any made-up number, such as DEMO-1234", capitalisation: .characters)
                    .disabled(model.savedBiller != nil)
                AccountPicker(label: "Pay from", accounts: bills.accounts, selection: $model.accountID)
                AmountField(text: $model.amountText, error: amountError)
                if model.savedBiller == nil {
                    Toggle("Save and remind me", isOn: $model.shouldSave.animation())
                    if model.shouldSave {
                        NovaTextField(label: "Nickname (optional)", text: $model.nickname, capitalisation: .sentences)
                        Stepper("Due on day \(model.dueDay) of the month", value: $model.dueDay, in: 1...28)
                    }
                }
                Button("Review") { flow = draft.map(bills.payFlow) }.buttonStyle(.novaPrimary).disabled(draft == nil)
            }
            .task {
                model.accountID = model.accountID ?? bills.accounts.first?.id
                await model.load()
            }
        }
    }
}
