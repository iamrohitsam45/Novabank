import SwiftUI

struct NotificationsView: View {
    private let app: AppContainer
    @State private var model: NotificationsModel

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: NotificationsModel(notifications: app.dependencies.notifications, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { items in
                LazyVStack(spacing: 10) {
                    if items.isEmpty { EmptyStateView(symbol: "bell.slash", title: "All quiet", message: "Payment, security and reminder alerts appear here.") }
                    ForEach(items) { item in
                        Button { open(item) } label: { row(item) }.buttonStyle(.plain).task { await model.loadMoreIfNeeded(after: item) }
                    }
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Notifications")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Read all") { Task { await model.markAllRead() } }.disabled(model.unreadCount == 0) }
        }
        .task { await model.load() }
    }

    private func open(_ item: AppNotification) {
        Task { await model.markRead(item) }
        if let link = item.link { app.open(link) }
    }

    private func row(_ item: AppNotification) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: item.symbol, colour: item.kind == "PAYMENT_FAILED" ? Palette.danger : Palette.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.title).font(.body.weight(item.isRead ? .regular : .semibold))
                Text(verbatim: item.body).font(.subheadline).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.leading)
                Text(item.createdAt, format: .relative(presentation: .named)).font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 0)
            if !item.isRead { Circle().fill(Palette.blue).frame(width: 9, height: 9).padding(.top, 6) }
        }
        .novaCard()
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.isRead ? Text("Read") : Text("Unread"))
    }
}
