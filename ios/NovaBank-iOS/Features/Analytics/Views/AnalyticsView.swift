import Charts
import SwiftUI

struct AnalyticsView: View {
    private let app: AppContainer
    @State private var model: AnalyticsModel
    @State private var isAddingBudget = false

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: AnalyticsModel(planning: app.dependencies.planning))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Layout.spacing) {
                Picker("Month", selection: $model.month) {
                    ForEach(model.months, id: \.self) { Text(verbatim: MonthLabel.long($0)).tag($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LoadableView(state: model.overview, retry: model.loadOverview) { overview in
                    VStack(spacing: Layout.spacing) {
                        SummaryCard(overview: overview)
                        CategoryChart(overview: overview)
                        WeeklyChart(weeks: overview.weekly)
                        BudgetsCard(budgets: overview.budgets, add: { isAddingBudget = true }, remove: { category in Task { _ = await model.removeBudget(category) } })
                    }
                }
                TrendCard(model: model)
                Button { app.coordinator.push(.insights) } label: { Label("Insights and smart search", systemImage: "sparkles") }.buttonStyle(.novaSecondary)
            }
            .padding()
        }
        .refreshable {
            await model.loadOverview()
            await model.loadTrend()
        }
        .novaScreen("Spending", large: true)
        .task(id: "\(model.month)-\(app.revision.value)") { await model.loadOverview() }
        .task(id: "\(model.trendLength)-\(app.revision.value)") { await model.loadTrend() }
        .errorAlert($model.error)
        .sheet(isPresented: $isAddingBudget) { BudgetSheet(model: model) }
    }
}

private struct ChartCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.novaHeadline).accessibilityAddTraits(.isHeader)
            content
        }
        .novaCard()
    }
}

private struct SummaryCard: View {
    let overview: SpendingOverview

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InfoRow(label: "Income", value: overview.income.formatted)
            InfoRow(label: "Spent", value: overview.expenses.formatted)
            InfoRow(label: "Spent the month before", value: overview.previousExpenses.formatted)
            InfoRow(label: "Kept", value: "\(overview.savingsPercentage)%")
            if let top = overview.highestCategory { InfoRow(label: "Highest category", value: top.title) }
        }
        .novaCard()
    }
}

private struct CategoryChart: View {
    let overview: SpendingOverview
    @State private var angle: Double?

    /// The slice under the finger.
    private var selected: CategorySpending? {
        guard let angle else { return nil }
        var total = 0.0
        return overview.categories.first {
            total += $0.amount.chartValue
            return angle <= total
        }
    }

    var body: some View {
        ChartCard(title: "By category") {
            if overview.categories.isEmpty {
                Text("No spending in this month.").foregroundStyle(Palette.secondaryText)
            } else {
                Chart(overview.categories) { item in
                    SectorMark(angle: .value("Amount", item.amount.chartValue), innerRadius: .ratio(0.62), angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(item.category.colour)
                        .opacity(selected == nil || selected == item ? 1 : 0.35)
                        .accessibilityLabel(Text(LocalizedStringKey(item.category.title)))
                        .accessibilityValue("\(item.amount.spoken), \(item.percentage) percent")
                }
                .chartAngleSelection(value: $angle)
                .frame(height: 220)
                .overlay {
                    VStack(spacing: 2) {
                        Text(selected.map { LocalizedStringKey($0.category.title) } ?? "Total").font(.caption).foregroundStyle(Palette.secondaryText)
                        Text(verbatim: (selected?.amount ?? overview.expenses).formatted).font(.novaAmount)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                // Names and numbers as text, so nothing depends on telling colours apart.
                ForEach(overview.categories) { item in
                    HStack {
                        Image(systemName: item.category.symbol).foregroundStyle(item.category.colour).frame(width: 24)
                        Text(LocalizedStringKey(item.category.title))
                        Spacer()
                        Text(verbatim: "\(item.amount.formatted) · \(item.percentage)%").monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
    }
}

private struct WeeklyChart: View {
    let weeks: [WeeklySpending]

    var body: some View {
        ChartCard(title: "By week") {
            Chart(weeks) { item in
                BarMark(x: .value("Week", "W\(item.week)"), y: .value("Spent", item.amount.chartValue))
                    .cornerRadius(6)
                    .foregroundStyle(Palette.blue)
                    .accessibilityLabel("Week \(item.week)")
                    .accessibilityValue(Text(verbatim: item.amount.spoken))
            }
            .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
            .frame(height: 180)
        }
    }
}

private struct TrendCard: View {
    @Bindable var model: AnalyticsModel
    @State private var month: String?

    private var selected: MonthlyFlow? { model.trend.value?.first { $0.label == month } }

    var body: some View {
        ChartCard(title: "Income and spending") {
            Picker("Period", selection: $model.trendLength) {
                Text("3 months").tag(3)
                Text("6 months").tag(6)
                Text("1 year").tag(12)
            }
            .pickerStyle(.segmented)
            LoadableView(state: model.trend, retry: model.loadTrend) { flows in
                VStack(alignment: .leading, spacing: 10) {
                    Chart(flows) { flow in
                        bar(flow, "Income", flow.income, Palette.emerald)
                        bar(flow, "Spending", flow.expenses, Palette.blue)
                    }
                    .chartForegroundStyleScale(["Income": Palette.emerald, "Spending": Palette.blue])
                    .chartXSelection(value: $month)
                    .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
                    .frame(height: 210)
                    if let selected {
                        Text("\(MonthLabel.long(selected.month)): \(selected.income.formatted) in, \(selected.expenses.formatted) out").font(.novaCaption)
                    } else {
                        Text("Touch a month to see its numbers.").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                    }
                }
            }
        }
    }

    private func bar(_ flow: MonthlyFlow, _ series: String, _ amount: Money, _ colour: Color) -> some ChartContent {
        BarMark(x: .value("Month", flow.label), y: .value("Amount", amount.chartValue))
            .position(by: .value("Type", series))
            .foregroundStyle(by: .value("Type", series))
            .cornerRadius(4)
            .opacity(month == nil || month == flow.label ? 1 : 0.4)
            .accessibilityLabel("\(MonthLabel.long(flow.month)), \(series)")
            .accessibilityValue(Text(verbatim: amount.spoken))
    }
}

private struct BudgetsCard: View {
    let budgets: [BudgetProgress]
    let add: () -> Void
    let remove: (TransactionCategory) -> Void

    var body: some View {
        VStack(spacing: 14) {
            SectionHeader(title: "Budgets", actionTitle: "Set budget", action: add)
            if budgets.isEmpty { Text("Set a monthly limit for a category and watch it here.").font(.subheadline).foregroundStyle(Palette.secondaryText) }
            ForEach(budgets) { budget in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(LocalizedStringKey(budget.category.title)).font(.subheadline.weight(.medium))
                        Spacer()
                        Text(verbatim: "\(budget.percentage)%").font(.subheadline.monospacedDigit()).foregroundStyle(budget.isOver ? Palette.danger : Palette.secondaryText)
                    }
                    ProgressBar(fraction: budget.fraction, colour: budget.isOver ? Palette.danger : budget.percentage >= 80 ? Palette.warning : Palette.emerald)
                    Text("\(budget.spent.formatted) of \(budget.limit.formatted)").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
                .accessibilityElement(children: .combine)
                .contextMenu { Button("Remove budget", systemImage: "trash", role: .destructive) { remove(budget.category) } }
                .accessibilityAction(named: "Remove budget") { remove(budget.category) }
            }
        }
        .novaCard()
    }
}

private struct BudgetSheet: View {
    let model: AnalyticsModel
    @Environment(\.dismiss) private var dismiss
    @State private var category = TransactionCategory.food
    @State private var amountText = ""

    var body: some View {
        FormSheet(title: "Monthly budget") {
            Picker("Category", selection: $category) { ForEach(TransactionCategory.spending) { Text(LocalizedStringKey($0.title)).tag($0) } }
            AmountField(text: $amountText)
            AsyncButton(title: "Save budget") {
                if case .success(let limit) = AmountValidator.validate(amountText), await model.setBudget(category, limit: limit) { dismiss() }
            }
            .buttonStyle(.novaPrimary)
            .disabled((try? AmountValidator.validate(amountText).get()) == nil)
        }
    }
}
