import SwiftUI

struct GoalsView: View {
    private let app: AppContainer
    @State private var model: GoalsModel
    @State private var isCreating = false

    init(app: AppContainer) {
        self.app = app
        _model = State(initialValue: GoalsModel(dependencies: app.dependencies, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { goals in
                LazyVStack(spacing: 12) {
                    if goals.isEmpty { EmptyStateView(symbol: "target", title: "No goals yet", message: "Create a goal and NovaBank suggests a monthly amount.") }
                    ForEach(goals) { goal in
                        Button { app.coordinator.push(.goal(id: goal.id)) } label: { GoalRow(goal: goal) }.buttonStyle(.plain)
                    }
                    Button("New goal") { isCreating = true }.buttonStyle(.novaPrimary)
                }
            }
            .padding()
        }
        .refreshable { await model.load() }
        .novaScreen("Savings goals")
        .task(id: app.revision.value) { await model.load() }
        .sheet(isPresented: $isCreating) { NewGoalSheet(model: model) }
    }
}

private struct GoalRow: View {
    let goal: SavingsGoal
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadge(symbol: goal.kind.symbol, colour: Palette.emerald)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: goal.name).font(.novaHeadline)
                    Text("\(goal.saved.formatted) of \(goal.target.formatted)").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
                Spacer()
                Text(verbatim: "\(goal.percentage)%").font(.novaAmount)
            }
            ProgressBar(fraction: goal.fraction)
        }
        .novaCard()
        .accessibilityElement(children: .combine)
    }
}

private struct NewGoalSheet: View {
    let model: GoalsModel
    @Environment(\.dismiss) private var dismiss
    @State private var kind = SavingsGoal.Kind.emergencyFund
    @State private var name = ""
    @State private var amountText = ""
    @State private var date = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now

    private var target: Money? { try? AmountValidator.validate(amountText).get() }
    private var finalName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? kind.title : name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        FormSheet(title: "New goal") {
            Picker("Goal", selection: $kind) { ForEach(SavingsGoal.Kind.allCases) { Label(LocalizedStringKey($0.title), systemImage: $0.symbol).tag($0) } }
            NovaTextField(label: "Name (optional)", text: $name, capitalisation: .sentences)
            AmountField(text: $amountText)
            DatePicker("Target date", selection: $date, in: (Date.now + 86_400)..., displayedComponents: .date)
            if let target {
                Label("Save \(GoalCalculator.monthlyContribution(target: target, saved: .zero, until: date).formatted) a month to get there.", systemImage: "lightbulb.fill").font(.subheadline).foregroundStyle(Palette.emerald)
            }
            if let error = model.error { Text(verbatim: error).font(.novaCaption).foregroundStyle(Palette.danger) }
            AsyncButton(title: "Create goal", isBusy: model.isBusy) {
                if let target, await model.create(name: finalName, kind: kind, target: target, date: date) { dismiss() }
            }
            .buttonStyle(.novaPrimary).disabled(target == nil)
        }
    }
}

struct GoalDetailView: View {
    private let app: AppContainer
    private let id: String
    @State private var model: GoalsModel
    @State private var direction: GoalMove.Direction?
    @State private var isDeleting = false

    init(id: String, app: AppContainer) {
        self.id = id
        self.app = app
        _model = State(initialValue: GoalsModel(dependencies: app.dependencies, revision: app.revision))
    }

    var body: some View {
        ScrollView {
            LoadableView(state: model.state, retry: model.load) { _ in
                if let goal = model.goal(id: id) { content(goal) } else { EmptyStateView(symbol: "target", title: "Goal not found", message: "It may have been deleted.") }
            }
            .padding()
        }
        .novaScreen("Goal")
        .task(id: app.revision.value) { await model.load() }
        .errorAlert($model.error)
        .sheet(item: $direction) { direction in
            if let goal = model.goal(id: id) { MoveMoneySheet(goal: goal, direction: direction, model: model) }
        }
        .confirmationDialog("Delete this goal?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete goal", role: .destructive) { Task { if await model.delete(id: id) { app.coordinator.pop() } } }
        }
    }

    private func content(_ goal: SavingsGoal) -> some View {
        VStack(spacing: Layout.spacing) {
            ZStack {
                Circle().stroke(Palette.field, lineWidth: 16)
                Circle().trim(from: 0, to: goal.fraction).stroke(Palette.emerald, style: StrokeStyle(lineWidth: 16, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.easeOut, value: goal.fraction)
                VStack {
                    Text(verbatim: "\(goal.percentage)%").font(.largeTitle.bold())
                    Text("saved").font(.novaCaption).foregroundStyle(Palette.secondaryText)
                }
            }
            .frame(width: 180, height: 180).padding(.vertical, 12)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(goal.percentage) percent saved")
            Text(verbatim: goal.name).font(.novaTitle).multilineTextAlignment(.center)
            VStack(spacing: 12) {
                InfoRow(label: "Saved", value: goal.saved.formatted)
                InfoRow(label: "Target", value: goal.target.formatted)
                InfoRow(label: "Target date", value: APIClient.parseDate(goal.targetDate + "T00:00:00Z")?.formatted(date: .long, time: .omitted) ?? goal.targetDate)
                if !goal.isCompleted { InfoRow(label: "Suggested each month", value: goal.suggestedMonthly.formatted) }
            }
            .novaCard()
            Button("Add money") { direction = .contribute }.buttonStyle(.novaPrimary).disabled(goal.isCompleted)
            Button("Withdraw") { direction = .withdraw }.buttonStyle(.novaSecondary).disabled(goal.saved == .zero)
            Button("Delete goal") { isDeleting = true }.buttonStyle(.novaDestructive).disabled(goal.saved > .zero)
            if goal.saved > .zero { Text("Withdraw the money before deleting the goal.").font(.novaCaption).foregroundStyle(Palette.secondaryText) }
        }
    }
}

extension GoalMove.Direction: Identifiable { var id: Self { self } }

private struct MoveMoneySheet: View {
    let goal: SavingsGoal
    let direction: GoalMove.Direction
    let model: GoalsModel
    @State private var accountID: String?
    @State private var amountText = ""
    @State private var flow: PaymentFlow<SavingsGoal>?
    @State private var submitted: GoalMove?

    private var isAdding: Bool { direction == .contribute }
    private var account: BankAccount? { model.accounts.first { $0.id == accountID } }
    private var amount: Result<Money, AmountProblem> { AmountValidator.validate(amountText, available: isAdding ? account?.available : goal.saved) }

    var body: some View {
        if let flow, let submitted {
            PaymentConfirmationView(title: isAdding ? "Add money" : "Withdraw", amount: submitted.amount, lines: [.init(label: "Goal", value: goal.name), .init(label: "Account", value: account?.nickname ?? "")], flow: flow) { updated in
                VStack(spacing: Layout.spacing) {
                    if updated.isCompleted, isAdding { CelebrationView() } else {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 60)).foregroundStyle(Palette.emerald).accessibilityHidden(true)
                    }
                    Text(updated.isCompleted && isAdding ? "Goal reached!" : isAdding ? "Money added" : "Money withdrawn").font(.novaTitle).accessibilityIdentifier("paymentSuccess")
                    InfoRow(label: "Saved now", value: updated.saved.formatted).novaCard()
                }
                .padding(.top, 20)
            }
        } else {
            FormSheet(title: isAdding ? "Add money" : "Withdraw") {
                AccountPicker(label: isAdding ? "From" : "To", accounts: model.accounts, selection: $accountID)
                AmountField(text: $amountText, error: problem)
                Button("Continue") {
                    guard let accountID, case .success(let amount) = amount else { return }
                    let move = GoalMove(goalID: goal.id, accountID: accountID, amount: amount, direction: direction)
                    submitted = move
                    flow = model.moveFlow(move)
                }
                .buttonStyle(.novaPrimary).disabled(problem != nil || amountText.isEmpty || accountID == nil)
            }
            .onAppear {
                accountID = accountID ?? model.accounts.first?.id
                if isAdding, amountText.isEmpty { amountText = min(goal.suggestedMonthly, goal.remaining).editable }
            }
        }
    }

    private var problem: String? { if !amountText.isEmpty, case .failure(let problem) = amount { problem.message } else { nil } }
}
