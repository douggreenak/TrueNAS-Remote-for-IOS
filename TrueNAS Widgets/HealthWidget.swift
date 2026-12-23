import SwiftUI
import WidgetKit

@main
struct HealthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "health", provider: HealthProvider()) { entry in
            HealthEntryView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Server Health")
        .description("Pools and alerts, as of the app\u{2019}s last check.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct HealthEntry: TimelineEntry {
    let date: Date
    let snapshot: ServerSnapshot?
}

/// Shows what the app last saved. The widget itself never contacts the server.
struct HealthProvider: TimelineProvider {
    private static let example = ServerSnapshot(
        server: "truenas", level: .healthy, title: "Everything looks healthy",
        pools: [.init(name: "tank", status: "Online", isHealthy: true, usedFraction: 0.46)], alerts: [], alertCount: 0, date: Date())

    func placeholder(in context: Context) -> HealthEntry { HealthEntry(date: Date(), snapshot: Self.example) }

    func getSnapshot(in context: Context, completion: @escaping (HealthEntry) -> Void) {
        completion(HealthEntry(date: Date(), snapshot: ServerSnapshot.load() ?? (context.isPreview ? Self.example : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HealthEntry>) -> Void) {
        let now = Date()
        let snapshot = ServerSnapshot.load()
        var entries = [HealthEntry(date: now, snapshot: snapshot)]
        if let snapshot, !snapshot.isStale(at: now) {
            entries.append(HealthEntry(date: snapshot.date.addingTimeInterval(ServerSnapshot.staleAfter), snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .never))   // the app reloads it after each check
    }
}

private struct HealthEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HealthEntry

    var body: some View {
        HealthWidgetView(snapshot: entry.snapshot,
                         size: family == .systemMedium ? .medium : family == .accessoryRectangular ? .lockScreen : .small,
                         now: entry.date)
    }
}
