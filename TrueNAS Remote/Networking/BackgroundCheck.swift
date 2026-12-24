import BackgroundTasks
import UserNotifications
import WidgetKit

/// Checks the server's health now and then while the app is closed, for the widgets and
/// for alert notifications. iOS decides when, and how often.
enum BackgroundCheck {
    static let id = "douggreenak.TrueNAS-Remote.health"

    static func schedule() {
        guard !DemoServer.isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func run(server: String, notify: Bool) async {
        schedule()
        let network = TrueNASNetworkManager.shared
        // Without both, the widgets keep the last state and its age.
        guard let pools = try? await network.fetchPools(), let alerts = try? await network.fetchAlerts(), !Task.isCancelled else { return }
        publish(server: server, pools: pools, alerts: alerts)
        if notify { await AlertNotifier.post(alerts, server: server) }
        AlertNotifier.markSeen(alerts)
    }

    static func publish(server: String, pools: [StoragePool], alerts: [TrueNASAlert]) {
        let new = ServerSnapshot(server: server, pools: pools, alerts: alerts)
        let old = ServerSnapshot.load()
        new.save()
        // iOS limits reloads, and the age counts up by itself.
        if old == nil || !new.says(sameAs: old!) || new.date.timeIntervalSince(old!.date) > 600 { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// The saved state belongs to another server.
    static func forget() {
        ServerSnapshot.clear()
        AlertNotifier.forget()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension ServerSnapshot {
    init(server: String, pools: [StoragePool], alerts: [TrueNASAlert], date: Date = Date()) {
        let health = HealthSummary(pools: pools, alerts: alerts)
        let active = alerts.filter { !$0.dismissed }.sorted { $0.level.sortPriority < $1.level.sortPriority }
        self.init(server: server,
                  level: health.level == .critical ? .critical : health.level == .healthy ? .healthy : .warning,
                  title: health.issues.first?.text ?? health.title,
                  // Pools with problems first, as there is room for only a few.
                  pools: pools.sorted { !$0.status.isHealthy && $1.status.isHealthy }
                      .map { Pool(name: $0.name, status: $0.status.label, isHealthy: $0.status.isHealthy, usedFraction: $0.usedFraction) },
                  alerts: active.prefix(3).map(\.message), alertCount: active.count, date: date)
    }

    func says(sameAs other: ServerSnapshot) -> Bool {
        server == other.server && level == other.level && title == other.title && pools == other.pools && alerts == other.alerts && alertCount == other.alertCount
    }
}

/// Tells about alerts that are new since the app or its last background check saw them.
enum AlertNotifier {
    private static let key = "seenAlerts"

    static func fresh(_ alerts: [TrueNASAlert], seen: Set<String>) -> [TrueNASAlert] {
        alerts.filter { !$0.dismissed && [.critical, .error, .warning].contains($0.level) && !seen.contains($0.id) }
            .sorted { $0.level.sortPriority < $1.level.sortPriority }
    }

    static func markSeen(_ alerts: [TrueNASAlert]) { UserDefaults.standard.set(alerts.map(\.id), forKey: key) }
    static func forget() { UserDefaults.standard.removeObject(forKey: key) }

    static func post(_ alerts: [TrueNASAlert], server: String) async {
        let new = fresh(alerts, seen: Set(UserDefaults.standard.stringArray(forKey: key) ?? []))
        guard let worst = new.first else { return }
        let content = UNMutableNotificationContent()
        content.title = server
        content.subtitle = new.count == 1 ? "\(worst.level.label) alert" : "\(new.count) new alerts"
        content.body = worst.message
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: worst.id, content: content, trigger: nil))
    }

    /// Asks iOS for permission. False if it was refused, now or earlier.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}

/// Opens the alerts when a notification is tapped.
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { Navigator.shared.showActivity(.alerts) }
    }
}
