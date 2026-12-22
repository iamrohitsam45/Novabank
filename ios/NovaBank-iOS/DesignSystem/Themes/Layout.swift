import SwiftUI

enum Layout {
    static let spacing: CGFloat = 16
    static let radius: CGFloat = 18
    static let controlRadius: CGFloat = 14
    /// Apple's minimum comfortable touch target.
    static let minimumTarget: CGFloat = 44
}

extension View {
    /// Rounded surface used for every grouped block of content.
    func novaCard(padding: CGFloat = Layout.spacing) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: .rect(cornerRadius: Layout.radius))
    }

    /// Standard page: brand background and navigation bar.
    func novaScreen(_ title: LocalizedStringKey, large: Bool = false) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(large ? .large : .inline)
            .toolbarBackground(Palette.background, for: .navigationBar)
            .background(Palette.background.ignoresSafeArea())
    }

    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Something needs attention", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: message.wrappedValue ?? "")
        }
    }
}

extension UserProfile.Theme {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
