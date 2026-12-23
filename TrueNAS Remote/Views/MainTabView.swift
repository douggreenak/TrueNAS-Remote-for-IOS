import SwiftUI

struct MainTabView: View {
    @Environment(SystemViewModel.self)  private var system
    @Environment(SettingsViewModel.self) private var settings
    @State private var showSetup = false
    @State private var customization = TabViewCustomization()

    var body: some View {
        TabView {
            Tab("Dashboard", systemImage: "gauge.with.dots.needle.bottom.50percent") {
                NavigationStack { DashboardView() }
                    .toolbarTitleDisplayMode(.inline)
                    .jobsBar()
            }
            .customizationID("tab.dashboard")

            TabSection("Data") {
                Tab("Storage", systemImage: "externaldrive.fill") {
                    NavigationStack { StorageRootView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.storage")

                Tab("Network", systemImage: "network") {
                    NavigationStack { NetworkView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.network")

                Tab("Shares", systemImage: "folder.fill.badge.person.crop") {
                    NavigationStack { SharesView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.shares")

                Tab("Data Protection", systemImage: "shield.checkered") {
                    NavigationStack { DataProtectionView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.dataprotection")
            }

            TabSection("Management") {
                Tab("Services", systemImage: "server.rack") {
                    NavigationStack { ServicesView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.services")

                Tab("Reporting", systemImage: "chart.xyaxis.line") {
                    NavigationStack { ReportingView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.reporting")
            }

            TabSection("Administration") {
                Tab("System", systemImage: "gearshape.2.fill") {
                    NavigationStack { SystemView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .badge(system.criticalCount > 0 ? system.criticalCount : 0)
                .customizationID("tab.system")

                Tab("Settings", systemImage: "wrench.and.screwdriver.fill") {
                    NavigationStack { SettingsView() }
                        .toolbarTitleDisplayMode(.inline)
                        .jobsBar()
                }
                .customizationID("tab.settings")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        .sheet(isPresented: $showSetup) {
            SetupWizardView()
                .environment(settings)
                .interactiveDismissDisabled()
        }
        .task {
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
