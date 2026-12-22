import SwiftUI

struct CardsView: View {
    private let app: AppContainer
    @State private var model: CardsModel
    @State private var sheet: Sheet?
    @State private var isReplacing = false

    private enum Sheet: String, Identifiable {
        case limits, purchase
        var id: Self { self }
    }

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: CardsModel(dependencies: app.dependencies, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { cards in
                VStack(spacing: Layout.spacing) {
                    if cards.isEmpty {
                        EmptyStateView(symbol: "creditcard", title: "No virtual card yet", message: "Create a fictional card linked to one of your accounts.")
                    } else {
                        TabView(selection: $model.selectedID) {
                            ForEach(cards) { BankCardView(card: $0).padding(.horizontal, 2).padding(.bottom, cards.count > 1 ? 44 : 4).tag(Optional($0.id)) }
                        }
                        .tabViewStyle(.page(indexDisplayMode: cards.count > 1 ? .always : .never))
                        .indexViewStyle(.page(backgroundDisplayMode: .always))
                        .frame(height: cards.count > 1 ? 280 : 240)
                        if let card = model.selected { controls(card) }
                    }
                    ForEach(model.accountsWithoutCard) { account in
                        AsyncButton(title: "Create card for \(account.nickname)", isBusy: model.isBusy) { await model.create(for: account) }.buttonStyle(.novaSecondary)
                    }
                    Text("Simulated cards. They have no real number or security code and cannot be used in shops.").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Cards", large: true)
        .task(id: app.revision.value) { await model.load() }
        .onChange(of: model.message) { _, message in
            guard let message else { return }
            app.toast = message
            model.message = nil
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .limits: if let card = model.selected { LimitsSheet(card: card, model: model) }
            case .purchase: PurchaseSheet(app: app, model: model)
            }
        }
        .confirmationDialog("Replace this card?", isPresented: $isReplacing, titleVisibility: .visible) {
            Button("Replace card", role: .destructive) { Task { await model.replace() } }
        } message: {
            Text("The current card stops working at once. Limits and controls carry over.")
        }
    }

    private func controls(_ card: VirtualCard) -> some View {
        VStack(spacing: Layout.spacing) {
            AsyncButton(title: card.isFrozen ? "Unfreeze card" : "Freeze card", isBusy: model.isBusy) { await model.toggleFrozen() }
                .buttonStyle(.novaPrimary).accessibilityIdentifier("toggleFreeze").sensoryFeedback(.impact, trigger: card.isFrozen)
            VStack(spacing: 14) {
                Toggle("Online payments", isOn: Binding { card.onlineEnabled } set: { on in Task { await model.setControls(online: on, international: card.internationalEnabled) } })
                Toggle("International payments", isOn: Binding { card.internationalEnabled } set: { on in Task { await model.setControls(online: card.onlineEnabled, international: on) } })
                Divider()
                InfoRow(label: "Per payment", value: card.perTransactionLimit.formatted)
                InfoRow(label: "Per month", value: card.monthlyLimit.formatted)
            }
            .disabled(model.isBusy)
            .novaCard()
            Button("Change limits") { sheet = .limits }.buttonStyle(.novaSecondary)
            Button("Card transactions") { app.coordinator.push(.transactions(accountID: nil, cardID: card.id)) }.buttonStyle(.novaSecondary)
            Button("Try a demo payment") { sheet = .purchase }.buttonStyle(.novaSecondary)
            Button("Replace card") { isReplacing = true }.buttonStyle(.novaDestructive)
        }
    }
}

private struct LimitsSheet: View {
    let model: CardsModel
    @Environment(\.dismiss) private var dismiss
    @State private var perPayment: String
    @State private var perMonth: String

    init(card: VirtualCard, model: CardsModel) {
        self.model = model
        _perPayment = State(initialValue: card.perTransactionLimit.editable)
        _perMonth = State(initialValue: card.monthlyLimit.editable)
    }

    private var limits: (Money, Money)? {
        guard case .success(let payment) = AmountValidator.validate(perPayment), case .success(let month) = AmountValidator.validate(perMonth), payment <= month else { return nil }
        return (payment, month)
    }

    var body: some View {
        FormSheet(title: "Card limits") {
            Text("Per payment").font(.novaHeadline)
            AmountField(text: $perPayment)
            Text("Per month").font(.novaHeadline)
            AmountField(text: $perMonth)
            if limits == nil { Text("Enter two amounts. The payment limit cannot be above the monthly limit.").font(.novaCaption).foregroundStyle(Palette.danger) }
            AsyncButton(title: "Save limits", isBusy: model.isBusy) {
                if let limits, await model.setLimits(perTransaction: limits.0, monthly: limits.1) { dismiss() }
            }
            .buttonStyle(.novaPrimary).disabled(limits == nil)
        }
    }
}

private struct PurchaseSheet: View {
    let app: AppContainer
    let model: CardsModel
    @State private var merchant = "Demo Coffee House"
    @State private var amountText = "250"
    @State private var category = TransactionCategory.food
    @State private var isOnline = false
    @State private var isInternational = false
    @State private var flow: PaymentFlow<Transaction>?

    private var purchase: CardPurchase? {
        guard case .success(let amount) = AmountValidator.validate(amountText), !merchant.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CardPurchase(merchant: merchant, amount: amount, category: category, isOnline: isOnline, isInternational: isInternational)
    }

    var body: some View {
        if let flow, let purchase {
            PaymentConfirmationView(title: "Demo payment", amount: purchase.amount, lines: [.init(label: "Shop", value: purchase.merchant), .init(label: "Category", value: purchase.category.title)], flow: flow) {
                PaymentSuccessView(title: "Payment approved", transaction: $0, app: app)
            }
        } else {
            FormSheet(title: "Demo payment") {
                Text("Test how freezing, limits and controls affect a payment.").foregroundStyle(Palette.secondaryText)
                NovaTextField(label: "Shop", text: $merchant, capitalisation: .words)
                AmountField(text: $amountText)
                Picker("Category", selection: $category) { ForEach(TransactionCategory.spending) { Text(LocalizedStringKey($0.title)).tag($0) } }
                Toggle("Online payment", isOn: $isOnline)
                Toggle("International payment", isOn: $isInternational)
                Button("Continue") { flow = purchase.flatMap(model.purchaseFlow) }.buttonStyle(.novaPrimary).disabled(purchase == nil)
            }
        }
    }
}
