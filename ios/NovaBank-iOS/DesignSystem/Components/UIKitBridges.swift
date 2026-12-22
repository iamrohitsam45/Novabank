import PDFKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// PDFKit has no SwiftUI view, so this wraps the UIKit one.
struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

struct DocumentSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PDFPreview(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Document")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: url) }
                }
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// Notices any touch without taking it, to restart the idle timer.
struct TouchObserver: UIViewRepresentable {
    let onTouch: @MainActor () -> Void

    func makeUIView(context: Context) -> UIView { AnchorView(onTouch: onTouch) }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class AnchorView: UIView {
        private let recogniser: PassiveRecogniser
        init(onTouch: @escaping @MainActor () -> Void) {
            recogniser = PassiveRecogniser(onTouch: onTouch)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recogniser.view?.removeGestureRecognizer(recogniser)
            window?.addGestureRecognizer(recogniser)
        }
    }

    /// Fails immediately, so every touch still reaches its real target.
    private final class PassiveRecogniser: UIGestureRecognizer {
        private let onTouch: @MainActor () -> Void
        init(onTouch: @escaping @MainActor () -> Void) {
            self.onTouch = onTouch
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            onTouch()
            state = .failed
        }
    }
}
