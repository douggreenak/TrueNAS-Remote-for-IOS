import SwiftUI

struct MainTabView: View {
    @Environment(SystemViewModel.self)  private var system
    @Environment(SettingsViewModel.self) private var settings
    @State private var showSetup = false
    @State private var customization = TabViewCustomization()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Dashboard", systemImage: "gauge.with.dots.needle.bottom.50percent") {
                NavigationStack { DashboardView() }
                    .toolbarTitleDisplayMode(.inline)
                    .versionNotice().notices().jobsBar().offlineBanner()
            }
            .customizationID("tab.dashboard")

            TabSection("Data") {
                Tab("Storage", systemImage: "externaldrive.fill") {
                    NavigationStack { StorageRootView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.storage")

                Tab("Network", systemImage: "network") {
                    NavigationStack { NetworkView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.network")

                Tab("Shares", systemImage: "folder.fill.badge.person.crop") {
                    NavigationStack { SharesView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.shares")

                Tab("Data Protection", systemImage: "shield.checkered") {
                    NavigationStack { DataProtectionView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.dataprotection")
            }

            TabSection("Management") {
                Tab("Services", systemImage: "server.rack") {
                    NavigationStack { ServicesView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.services")

                Tab("Reporting", systemImage: "chart.xyaxis.line") {
                    NavigationStack { ReportingView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.reporting")
            }

            TabSection("Administration") {
                Tab("System", systemImage: "gearshape.2.fill") {
                    NavigationStack { SystemView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .badge(system.criticalCount > 0 ? system.criticalCount : 0)
                .customizationID("tab.system")

                Tab("Settings", systemImage: "wrench.and.screwdriver.fill") {
                    NavigationStack { SettingsView() }
                        .toolbarTitleDisplayMode(.inline)
                        .notices().jobsBar().offlineBanner()
                }
                .customizationID("tab.settings")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        .certificatePrompt()
        // Here rather than on the System screen, so its badge stays current.
        .reload(on: "alert.list") { await system.refresh(force: true) }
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
