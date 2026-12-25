import SwiftUI
import UserNotifications

@main
struct TrueNAS_RemoteApp: App {
    @State private var dashboard    = DashboardViewModel()
    @State private var storage      = StorageViewModel()
    @State private var network      = NetworkViewModel()
    @State private var shares       = SharesViewModel()
    @State private var dataProtect  = DataProtectionViewModel()
    @State private var services     = ServicesViewModel()
    @State private var reporting    = ReportingViewModel()
    @State private var system       = SystemViewModel()
    @State private var settings     = SettingsViewModel()

    @Environment(\.scenePhase) private var scenePhase

    init() { UNUserNotificationCenter.current().delegate = NotificationTaps.shared }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(dashboard)
                .environment(storage)
                .environment(network)
                .environment(shares)
                .environment(dataProtect)
                .environment(services)
                .environment(reporting)
                .environment(system)
                .environment(settings)
                .tint(settings.accentColor)
                .environment(\.isCompactMode, settings.compactMode)
                .environment(\.temperatureUnit, settings.temperatureUnit)
                .preferredColorScheme(DemoServer.forcedColorScheme)
        }
        .defaultSize(width: 1100, height: 750)
        .windowResizability(.contentMinSize)
        .onChange(of: settings.temperatureUnit) { WatchSyncManager.shared.use(settings.temperatureUnit) }
        .onChange(of: scenePhase) { if scenePhase == .background { BackgroundCheck.schedule() } }
        .backgroundTask(.appRefresh(BackgroundCheck.id)) { await checkInBackground() }
    }

    private func checkInBackground() async {
        guard settings.connection.canConnect else { return }
        await BackgroundCheck.run(server: settings.activeServer?.displayName ?? "TrueNAS", notify: settings.alertNotifications)
    }
}
