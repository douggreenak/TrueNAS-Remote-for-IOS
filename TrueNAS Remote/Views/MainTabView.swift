import SwiftUI

struct MainTabView: View {
    @Environment(SystemViewModel.self)  private var system
    @Environment(SettingsViewModel.self) private var settings
    @State private var showSetup = false
    private let navigator = Navigator.shared
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase

    /// An iPhone keeps its tab bar in landscape, so that turning it loses nothing.
    private var usesBrowse: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone || width == .compact
        #else
        false
        #endif
    }

    private func tab(_ section: AppSection) -> some TabContent<Navigator.Place> {
        Tab(section.title, systemImage: section.icon, value: Navigator.Place.section(section)) {
            NavigationStack { section.screen }
                .toolbarTitleDisplayMode(.inline)
                .versionNotice(if: section == .dashboard)
                .notices().jobsBar().offlineBanner()
        }
        .badge(section == .system ? system.criticalCount : 0)
    }

    private func browse(_ title: String, icon: String) -> some TabContent<Navigator.Place> {
        @Bindable var navigator = navigator
        return Tab(title, systemImage: icon, value: Navigator.Place.browse) {
            NavigationStack(path: $navigator.browsePath) { BrowseView() }
                .toolbarTitleDisplayMode(.inline)
                .notices().jobsBar().offlineBanner()
        }
    }

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.place) {
            if usesBrowse {
                ForEach(AppSection.phoneTabs) { tab($0) }
                browse("Browse", icon: "list.bullet").badge(system.criticalCount)
            } else {
                browse("Search", icon: "magnifyingglass")
                tab(.dashboard)
                ForEach(AppSection.groups, id: \.title) { group in
                    TabSection(group.title) {
                        ForEach(group.sections) { tab($0) }
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .onChange(of: usesBrowse, initial: true) { _, new in
            navigator.hasBrowse = new
            // Keep showing the same section when an iPad window changes width.
            if case .section(let section) = navigator.place { navigator.open(section) }
        }
        .connectionPrompts()
        // Here rather than on the System screen, so its badge stays current.
        .reload(on: "alert.list") {
            await system.refreshAlerts()
            // Seen here, so not worth a notification later.
            if scenePhase == .active, system.failures.loaded.contains("alerts") { AlertNotifier.markSeen(system.alerts) }
        }
        .sheet(isPresented: $navigator.showsActivity) { ActivityView() }
        .sheet(isPresented: $showSetup) {
            SetupWizardView()
                .environment(settings)
                .interactiveDismissDisabled()
        }
        .onChange(of: scenePhase) { old, new in
            // Only after a real trip to the background, not the first launch.
            if old == .background || (old == .inactive && new == .active) {
                if new == .active {
                    Task {
                        await ConnectionMonitor.shared.retry()
                        await AccountAccess.shared.refresh()
                    }
                }
            }
        }
        .task(id: settings.serverSwitchToken) {
            AccountAccess.shared.reset()
            await AccountAccess.shared.refresh()
        }
        .task(id: settings.serverSwitchToken) {
            system.alerts = []
            JobCenter.shared.reset()
            await system.refreshAlerts()
            await JobCenter.shared.refresh()
        }
        .task {
            ConnectionMonitor.shared.start()
            if settings.hostURL.trimmingCharacters(in: .whitespaces).isEmpty, !DemoServer.isEnabled {
                showSetup = true
            }
        }
    }
}

#Preview {
    MainTabView()
        .environment(DashboardViewModel())
        .environment(StorageViewModel())
        .environment(NetworkViewModel())
        .environment(SharesViewModel())
        .environment(DataProtectionViewModel())
        .environment(ServicesViewModel())
        .environment(ReportingViewModel())
        .environment(SystemViewModel())
        .environment(SettingsViewModel())
}
