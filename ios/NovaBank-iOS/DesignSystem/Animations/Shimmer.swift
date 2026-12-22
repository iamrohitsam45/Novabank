import SwiftUI

/// Skeleton highlight. Stays still when Reduce Motion is on.
private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBright = false

    func body(content: Content) -> some View {
        content
            .redacted(reason: .placeholder)
            .opacity(isBright ? 1 : 0.55)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: isBright)
            .onAppear { if !reduceMotion { isBright = true } }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading")
    }
}

extension View {
    func skeleton() -> some View { modifier(Shimmer()) }
}

/// Shown once when a savings goal is reached.
struct CelebrationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOut = false
    private let colours: [Color] = [Palette.emerald, Palette.blue, .orange, .pink]

    var body: some View {
        ZStack {
            ForEach(0..<16, id: \.self) { index in
                let angle = Double(index) / 16 * 2 * .pi
                Circle()
                    .fill(colours[index % colours.count])
                    .frame(width: 9, height: 9)
                    .offset(x: isOut ? cos(angle) * 110 : 0, y: isOut ? sin(angle) * 110 : 0)
                    .opacity(isOut ? 0 : 1)
            }
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(Palette.emerald)
                .scaleEffect(isOut || reduceMotion ? 1 : 0.4)
        }
        .frame(height: 140)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 1.1, bounce: 0.3)) { isOut = true } }
        .sensoryFeedback(.success, trigger: isOut)
        .accessibilityHidden(true)
    }
}
