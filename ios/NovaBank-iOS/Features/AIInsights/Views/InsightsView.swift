import SwiftUI

struct InsightsView: View {
    private let app: AppContainer
    @State private var model: InsightsModel

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: InsightsModel(planning: app.dependencies.planning, transactions: app.dependencies.transactions))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.spacing) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText).accessibilityHidden(true)
                    TextField("Try: food over 500 last month", text: $model.query).submitLabel(.search).onSubmit { Task { await model.search() } }
                    if model.results != nil { Button { model.clearSearch() } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 14).frame(minHeight: 50).background(Palette.field, in: .rect(cornerRadius: Layout.controlRadius))

                if let results = model.results {
                    LoadableView(state: results, retry: model.search) { items in
                        LazyVStack(spacing: 4) {
                            if items.isEmpty { EmptyStateView(symbol: "magnifyingglass", title: "Nothing found", message: "Try a category, an amount or a month.") }
                            ForEach(items) { item in
                                Button { app.coordinator.push(.transaction(id: item.id)) } label: { TransactionRow(transaction: item, isHidden: app.preferences.hideBalances) }.buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    LoadableView(state: model.report, retry: model.load, content: report)
                }
            }
            .padding()
        }
        .novaScreen("Insights")
        .task(id: app.revision.value) { await model.load() }
    }

    private func report(_ report: InsightReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let narrative = report.narrative {
                VStack(alignment: .leading, spacing: 8) {
                    Label("AI summary", systemImage: "sparkles").font(.novaHeadline)
                    Text(verbatim: narrative)
                    Text("Written by AI from monthly totals only. It can be wrong.").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
                .novaCard()
            }
            ForEach(report.insights) { insight in
                HStack(alignment: .top, spacing: 12) {
                    IconBadge(symbol: symbol(insight.kind), colour: insight.kind == .unusual ? Palette.warning : Palette.blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: insight.title).font(.novaHeadline)
                        Text(verbatim: insight.detail).font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                }
                .novaCard()
                .accessibilityElement(children: .combine)
            }
            if !report.isAIGenerated { Text("Calculated by NovaBank from your own transactions, without AI.").font(.novaCaption).foregroundStyle(Palette.secondaryText) }
        }
    }

    private func symbol(_ kind: Insight.Kind) -> String {
        switch kind {
        case .summary: "chart.bar.fill"
        case .pattern: "arrow.triangle.branch"
        case .budget: "gauge.with.needle"
        case .savings: "leaf.fill"
        case .unusual: "exclamationmark.triangle.fill"
        }
    }
}
