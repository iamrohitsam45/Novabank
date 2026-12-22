import SwiftUI

struct EmptyStateView: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var actionTitle: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle { Button(actionTitle, action: action).buttonStyle(.borderedProminent) }
        }
    }
}

struct ErrorStateView: View {
    let message: String
    let retry: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Could not load this", systemImage: "wifi.exclamationmark")
        } description: {
            Text(verbatim: message)
        } actions: {
            Button("Try again") { Task { await retry() } }.buttonStyle(.borderedProminent)
        }
    }
}

/// Renders loading, failure and content the same way on every screen.
struct LoadableView<Value, Content: View>: View {
    let state: Loadable<Value>
    let retry: @MainActor () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading: SkeletonList()
        case .failed(let message): ErrorStateView(message: message, retry: retry)
        case .loaded(let value): content(value)
        }
    }
}

struct SkeletonList: View {
    var rows = 4
    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: 12) {
                    Circle().frame(width: 40, height: 40)
                    VStack(alignment: .leading) {
                        Text(verbatim: "Placeholder title")
                        Text(verbatim: "Placeholder").font(.novaCaption)
                    }
                    Spacer()
                    Text(verbatim: "₹0,000.00")
                }
                .foregroundStyle(Palette.secondaryText)
                .novaCard()
            }
        }
        .skeleton()
    }
}

struct OfflineBanner: View {
    let syncedAt: Date?

    var body: some View {
        Label {
            if let syncedAt {
                Text("Offline. Balances may be out of date. Last updated \(syncedAt.formatted(date: .abbreviated, time: .shortened)).")
            } else {
                Text("You are offline. Payments are not available.")
            }
        } icon: {
            Image(systemName: "wifi.slash")
        }
        .font(.novaCaption.weight(.medium))
        .foregroundStyle(Palette.warning)
        .novaCard(padding: 12)
        .accessibilityIdentifier("offlineBanner")
    }
}

/// Short confirmation at the bottom of the screen. Also spoken by VoiceOver.
private struct ToastModifier: ViewModifier {
    @Binding var message: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Text(verbatim: message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Palette.navyLight, in: .capsule)
                        .padding(.horizontal, 24).padding(.bottom, 20)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { self.message = nil }
                        .accessibilityIdentifier("toast")
                }
            }
            .animation(.easeInOut(duration: 0.25), value: message)
            .task(id: message) {
                guard let message else { return }
                AccessibilityNotification.Announcement(message).post()
                guard (try? await Task.sleep(for: .seconds(3.5))) != nil else { return }
                self.message = nil
            }
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}
