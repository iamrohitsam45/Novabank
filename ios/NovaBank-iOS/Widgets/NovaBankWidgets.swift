import ActivityKit
import SwiftUI
import WidgetKit

@main
struct NovaBankWidgetBundle: WidgetBundle {
    var body: some Widget {
        BalanceWidget()
        SpendingWidget()
        GoalWidget()
        TransferLiveActivity()
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: .now, snapshot: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? .sample : .load()))
    }
    /// The app reloads widgets when data changes, so the timeline needs no schedule of its own.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(Timeline(entries: [SnapshotEntry(date: .now, snapshot: .load())], policy: .never))
    }
}

extension WidgetSnapshot {
    static let sample = WidgetSnapshot(balanceMinor: 1_23_456_00, spentMinor: 18_240_00, spentPercentage: 22, topCategory: "Food", goal: Goal(name: "Vacation", percentage: 64), updatedAt: .now)
}

private struct WidgetFrame<Content: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let entry: SnapshotEntry
    @ViewBuilder let content: (WidgetSnapshot) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 0)
            if let snapshot = entry.snapshot { content(snapshot) } else { Text("Open NovaBank to start").font(.subheadline) }
            Spacer(minLength: 0)
            Text("Demo data").font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Palette.hero }
    }
}

struct BalanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Balance", provider: SnapshotProvider()) { entry in
            WidgetFrame(title: "Balance", symbol: "indianrupeesign.circle.fill", entry: entry) { snapshot in
                if let balance = snapshot.balanceMinor {
                    // Hidden by the system while the device is locked.
                    Text(verbatim: Money(minor: balance).formatted).font(.title3.bold()).minimumScaleFactor(0.5).lineLimit(1).privacySensitive()
                } else {
                    Label("Hidden", systemImage: "eye.slash.fill").font(.headline)
                }
            }
            .widgetURL(URL(string: "novabank://home"))
        }
        .configurationDisplayName("Balance")
        .description("Your total balance. Hidden until you allow amounts in Preferences.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SpendingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Spending", provider: SnapshotProvider()) { entry in
            WidgetFrame(title: "This month", symbol: "chart.pie.fill", entry: entry) { snapshot in
                if let spent = snapshot.spentMinor { Text(verbatim: Money(minor: spent).formatted).font(.title3.bold()).minimumScaleFactor(0.5).lineLimit(1).privacySensitive() }
                if let percentage = snapshot.spentPercentage { Text("\(percentage)% of income spent").font(.subheadline).privacySensitive() }
                if let category = snapshot.topCategory { Text("Most on \(category)").font(.caption).privacySensitive() }
            }
            .widgetURL(URL(string: "novabank://analytics"))
        }
        .configurationDisplayName("Spending")
        .description("How this month is going.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct GoalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Goal", provider: SnapshotProvider()) { entry in
            WidgetFrame(title: "Savings goal", symbol: "target", entry: entry) { snapshot in
                if let goal = snapshot.goal {
                    Text(verbatim: goal.name).font(.headline).lineLimit(2).privacySensitive()
                    ProgressView(value: Double(goal.percentage), total: 100) { Text(verbatim: "\(goal.percentage)%") }.tint(.green)
                } else {
                    Text("No open goal").font(.subheadline)
                }
            }
            .widgetURL(URL(string: "novabank://goals"))
        }
        .configurationDisplayName("Savings goal")
        .description("Progress towards your next goal.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TransferLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: context.state.status.symbol).font(.title2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.status.title).font(.headline)
                    if context.state.status == .reviewing {
                        if context.isStale { Text("Open NovaBank for the result").font(.caption) } else {
                            ProgressView(timerInterval: context.attributes.startedAt...context.attributes.settlesAt, countsDown: true).tint(.green)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding()
            .activityBackgroundTint(Palette.navy)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: context.state.status.symbol).font(.title2) }
                DynamicIslandExpandedRegion(.center) { Text(context.state.status.title).font(.headline) }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.status == .reviewing { ProgressView(timerInterval: context.attributes.startedAt...context.attributes.settlesAt, countsDown: true).tint(.green) }
                }
            } compactLeading: {
                Image(systemName: context.state.status.symbol)
            } compactTrailing: {
                if context.state.status == .reviewing {
                    Text(timerInterval: context.attributes.startedAt...context.attributes.settlesAt, countsDown: true).monospacedDigit().frame(maxWidth: 44)
                }
            } minimal: {
                Image(systemName: context.state.status.symbol)
            }
            .widgetURL(URL(string: "novabank://transactions"))
        }
    }
}

extension TransferActivityAttributes.ContentState.Status {
    var title: LocalizedStringKey {
        switch self {
        case .reviewing: "Transfer in review"
        case .completed: "Transfer complete"
        case .returned: "Transfer returned"
        }
    }
    var symbol: String {
        switch self {
        case .reviewing: "clock.fill"
        case .completed: "checkmark.circle.fill"
        case .returned: "arrow.uturn.backward.circle.fill"
        }
    }
}
