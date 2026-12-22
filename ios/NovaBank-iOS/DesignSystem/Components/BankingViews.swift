import SwiftUI

/// Text that hides behind dots when balances are hidden, for VoiceOver too.
struct AmountText: View {
    let amount: Money
    var isHidden = false

    var body: some View {
        Text(verbatim: isHidden ? "₹ ••••••" : amount.formatted)
            .privacySensitive()
            .contentTransition(.numericText())
            .accessibilityLabel(isHidden ? Text("Balance hidden") : Text(verbatim: amount.spoken))
    }
}

struct IconBadge: View {
    let symbol: String
    let colour: Color
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(colour)
            .frame(width: size, height: size)
            .background(colour.opacity(0.15), in: .circle)
            .accessibilityHidden(true)
    }
}

struct TransactionRow: View {
    let transaction: Transaction
    var isHidden = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconBadge(symbol: transaction.category.symbol, colour: transaction.category.colour)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: transaction.displayTitle).font(.body.weight(.medium)).lineLimit(2)
                HStack(spacing: 6) {
                    Text(transaction.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                    if transaction.status != .completed { StatusTag(status: transaction.status) }
                }
                .font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 8)
            Text(verbatim: isHidden ? "••••" : transaction.signedAmount)
                .font(.novaAmount)
                .strikethrough(transaction.status == .failed)
                .foregroundStyle(transaction.direction == .credit ? Palette.emerald : .primary)
                .privacySensitive()
                .layoutPriority(1)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isHidden ? Text(verbatim: transaction.displayTitle) : Text(verbatim: transaction.accessibilityText))
        .accessibilityAddTraits(.isButton)
    }
}

struct StatusTag: View {
    let status: Transaction.Status
    private var colour: Color {
        switch status {
        case .completed: Palette.emerald
        case .pending: Palette.warning
        case .failed: Palette.danger
        }
    }
    var body: some View {
        Text(LocalizedStringKey(status.title))
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(colour)
            .background(colour.opacity(0.15), in: .capsule)
    }
}

struct AccountRow: View {
    let account: BankAccount
    var isHidden = false

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: account.kind == .savings ? "leaf.fill" : "building.columns.fill", colour: account.kind == .savings ? Palette.emerald : Palette.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.nickname).font(.body.weight(.medium))
                Text("\(account.kind.title) \(account.maskedNumber)").font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 8)
            AmountText(amount: account.available, isHidden: isHidden).font(.novaAmount)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Clearly fictional: labelled DEMO, no network logo, no full number and no CVV.
struct BankCardView: View {
    let card: VirtualCard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: "NovaBank").font(.headline)
                Spacer()
                Text("DEMO CARD").font(.caption2.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.18), in: .capsule)
            }
            Spacer(minLength: 18)
            Text(verbatim: card.maskedNumber).font(.title3.weight(.semibold).monospaced()).minimumScaleFactor(0.6).lineLimit(1)
            Spacer(minLength: 14)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading) {
                    Text("Cardholder").font(.caption2).opacity(0.75)
                    Text(verbatim: card.cardholder).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Demo expiry").font(.caption2).opacity(0.75)
                    Text(verbatim: card.expiry).font(.subheadline.weight(.medium).monospacedDigit())
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 190)
        .background(Palette.hero, in: .rect(cornerRadius: 22))
        .overlay {
            if card.isFrozen {
                RoundedRectangle(cornerRadius: 22).fill(.ultraThinMaterial)
                    .overlay { Label("Frozen", systemImage: "snowflake").font(.title3.weight(.bold)) }
                    .transition(.opacity)
            }
        }
        .rotation3DEffect(.degrees(card.isFrozen && !reduceMotion ? 4 : 0), axis: (x: 1, y: 0, z: 0))
        .animation(reduceMotion ? nil : .spring(duration: 0.5), value: card.isFrozen)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Virtual demo card ending \(String(card.maskedNumber.suffix(4)))")
        .accessibilityValue(card.isFrozen ? Text("Frozen") : Text("Active"))
    }
}

struct InfoRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Palette.secondaryText)
                Spacer(minLength: 16)
                Text(verbatim: value).multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(Palette.secondaryText)
                Text(verbatim: value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

struct ProgressBar: View {
    let fraction: Double
    var colour = Palette.emerald

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Palette.field)
                .overlay(alignment: .leading) { Capsule().fill(colour).frame(width: proxy.size.width * min(1, max(0, fraction))) }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
