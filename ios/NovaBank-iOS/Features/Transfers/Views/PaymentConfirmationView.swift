import SwiftUI

/// Confirm, authorise and see the result. Shared by every kind of payment.
struct PaymentConfirmationView<Output: Sendable, Success: View>: View {
    struct Line: Identifiable {
        let label: LocalizedStringKey
        let value: String
        let id = UUID()
    }

    let title: LocalizedStringKey
    let amount: Money
    let lines: [Line]
    let flow: PaymentFlow<Output>
    @ViewBuilder let success: (Output) -> Success

    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Layout.spacing) {
                    switch flow.phase {
                    case .succeeded(let output): success(output)
                    case .declined(let message): outcome("xmark.octagon.fill", Palette.danger, "Payment declined", message, action: "Change and try again") { dismiss() }
                    default: confirmation
                    }
                }
                .padding()
            }
            .novaScreen(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(flow.output == nil ? "Cancel" : "Done") { dismiss() }.disabled(flow.isSubmitting).accessibilityIdentifier("closePayment")
                }
            }
        }
        .interactiveDismissDisabled(flow.isSubmitting)
        .sensoryFeedback(.success, trigger: flow.output != nil)
        .sensoryFeedback(.error, trigger: flow.confirmationError) { _, new in new != nil }
        .onChange(of: flow.isSubmitting) { _, isSubmitting in if !isSubmitting { pin = "" } }
        .onChange(of: pin) { _, value in if value.count == 6 { Task { await flow.confirm(pin: value) } } }
    }

    @ViewBuilder private var confirmation: some View {
        VStack(spacing: 12) {
            Text(verbatim: amount.formatted).font(.novaBalance).minimumScaleFactor(0.6).lineLimit(1).accessibilityLabel(Text(verbatim: amount.spoken))
            Divider()
            ForEach(lines) { InfoRow(label: $0.label, value: $0.value) }
        }
        .novaCard()

        if case .uncertain(let message) = flow.phase {
            Label { Text(verbatim: message) } icon: { Image(systemName: "questionmark.circle.fill") }.font(.subheadline).foregroundStyle(Palette.warning).novaCard()
        }
        if let error = flow.confirmationError {
            Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.circle.fill") }.font(.subheadline).foregroundStyle(Palette.danger).accessibilityIdentifier("confirmationError")
        }
        if !app.network.isOnline { OfflineBanner(syncedAt: nil) }

        if flow.isSubmitting {
            ProgressView("Sending securely").padding()
        } else {
            VStack(spacing: 14) {
                Text("Enter your PIN to confirm").font(.novaHeadline)
                OTPField(code: $pin, isSecure: true, label: "6-digit PIN")
                if app.session.canUseBiometrics {
                    Button { Task { await flow.confirmWithBiometrics() } } label: {
                        Label("Confirm with \(app.session.biometryKind.title)", systemImage: app.session.biometryKind.symbol)
                    }
                    .buttonStyle(.novaSecondary)
                }
            }
            .disabled(!app.network.isOnline && !app.configuration.usesDemoServer)
        }
    }

    private func outcome(_ symbol: String, _ colour: Color, _ title: LocalizedStringKey, _ message: String, action: LocalizedStringKey, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 56)).foregroundStyle(colour).accessibilityHidden(true)
            Text(title).font(.novaTitle)
            Text(verbatim: message).multilineTextAlignment(.center).foregroundStyle(Palette.secondaryText)
            Text("No money has moved.").font(.subheadline)
            Button(action, action: perform).buttonStyle(.novaPrimary)
        }
        .padding(.top, 30)
        .accessibilityIdentifier("paymentDeclined")
    }
}

/// Success content for payments that create a transaction. Follows it while it is in review.
struct PaymentSuccessView: View {
    let title: LocalizedStringKey
    @State private var status: TransferStatusModel
    @State private var receipt: TransactionDetailModel

    init(title: LocalizedStringKey, transaction: Transaction, app: AppContainer) {
        self.title = title
        _status = State(initialValue: TransferStatusModel(transaction: transaction, transfers: app.dependencies.transfers, revision: app.revision, activity: app.activity))
        _receipt = State(initialValue: TransactionDetailModel(id: transaction.id, transactions: app.dependencies.transactions, preview: transaction))
    }

    var body: some View {
        let transaction = status.transaction
        VStack(spacing: Layout.spacing) {
            Image(systemName: symbol(transaction.status)).font(.system(size: 60)).foregroundStyle(colour(transaction.status))
                .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
            Text(heading(transaction.status)).font(.novaTitle).multilineTextAlignment(.center).accessibilityIdentifier("paymentSuccess")
            if transaction.status == .pending, let settlesAt = transaction.settlesAt, settlesAt > .now {
                Text("Large transfers get a short review. The money is reserved.").font(.subheadline).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.center)
                ProgressView(timerInterval: Date.now...settlesAt, countsDown: true).accessibilityLabel("Time left in review")
            }
            VStack(spacing: 12) {
                InfoRow(label: "Amount", value: transaction.amount.formatted)
                InfoRow(label: "Reference", value: transaction.reference)
                InfoRow(label: "Details", value: transaction.title)
                InfoRow(label: "Date", value: transaction.createdAt.formatted(date: .abbreviated, time: .shortened))
            }
            .novaCard()
            AsyncButton(title: "Open receipt", isBusy: receipt.isDownloading) { await receipt.downloadReceipt() }.buttonStyle(.novaSecondary)
        }
        .padding(.top, 20)
        .task { await status.follow() }
        .errorAlert($receipt.error)
        .sheet(item: $receipt.receipt) { DocumentSheet(url: $0) }
    }

    private func heading(_ status: Transaction.Status) -> LocalizedStringKey {
        switch status {
        case .completed: title
        case .pending: "Transfer in review"
        case .failed: "Transfer returned"
        }
    }
    private func symbol(_ status: Transaction.Status) -> String {
        switch status {
        case .completed: "checkmark.circle.fill"
        case .pending: "clock.fill"
        case .failed: "arrow.uturn.backward.circle.fill"
        }
    }
    private func colour(_ status: Transaction.Status) -> Color {
        switch status {
        case .completed: Palette.emerald
        case .pending: Palette.warning
        case .failed: Palette.danger
        }
    }
}
