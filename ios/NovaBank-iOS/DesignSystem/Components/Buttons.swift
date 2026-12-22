import SwiftUI

struct NovaButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind = Kind.primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.novaHeadline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 30)
            .padding(.vertical, 11)
            .padding(.horizontal, Layout.spacing)
            .foregroundStyle(foreground)
            .background(background, in: .rect(cornerRadius: Layout.controlRadius))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(.rect)
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: Palette.blue
        case .destructive: Palette.danger
        }
    }
    private var background: Color { kind == .primary ? Palette.action : Palette.field }
}

extension ButtonStyle where Self == NovaButtonStyle {
    static var novaPrimary: NovaButtonStyle { NovaButtonStyle() }
    static var novaSecondary: NovaButtonStyle { NovaButtonStyle(kind: .secondary) }
    static var novaDestructive: NovaButtonStyle { NovaButtonStyle(kind: .destructive) }
}

/// A button for async work. Shows progress and ignores further taps until the work ends.
struct AsyncButton: View {
    let title: LocalizedStringKey
    var isBusy = false
    let action: @MainActor () async -> Void
    @State private var isRunning = false

    var body: some View {
        Button {
            guard !isRunning else { return }
            isRunning = true
            Task {
                await action()
                isRunning = false
            }
        } label: {
            ZStack {
                Text(title).opacity(isRunning || isBusy ? 0 : 1)
                if isRunning || isBusy { ProgressView().tint(.white) }
            }
        }
        .disabled(isRunning || isBusy)
        .accessibilityLabel(title)
        .accessibilityValue(isRunning || isBusy ? Text("Working") : Text(verbatim: ""))
    }
}
