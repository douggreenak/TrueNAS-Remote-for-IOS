import SwiftUI

/// The parts of the app, named and grouped as in the TrueNAS web interface.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, storage, datasets, shares, dataProtection, network
    case credentials, apps, vms, containers, services, reporting, system, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .dashboard:      "Dashboard"
        case .storage:        "Storage"
        case .datasets:       "Datasets"
        case .shares:         "Shares"
        case .dataProtection: "Data Protection"
        case .network:        "Network"
        case .credentials:    "Credentials"
        case .apps:           "Apps"
        case .vms:            "Virtual Machines"
        case .containers:     "Containers"
        case .services:       "Services"
        case .reporting:      "Reporting"
        case .system:         "System"
        case .settings:       "App Settings"
        }
    }

    var icon: String {
        switch self {
        case .dashboard:      "gauge.with.dots.needle.bottom.50percent"
        case .storage:        "externaldrive.fill"
        case .datasets:       "square.stack.3d.up.fill"
        case .shares:         "folder.fill.badge.person.crop"
        case .dataProtection: "shield.checkered"
        case .network:        "network"
        case .credentials:    "person.2.fill"
        case .apps:           "square.grid.2x2.fill"
        case .vms:            "desktopcomputer"
        case .containers:     "shippingbox.fill"
        case .services:       "server.rack"
        case .reporting:      "chart.xyaxis.line"
        case .system:         "gearshape.2.fill"
        case .settings:       "wrench.and.screwdriver.fill"
        }
    }

    /// Always in the iPhone tab bar. The rest are under Browse.
    static let phoneTabs: [AppSection] = [.dashboard, .storage, .shares, .apps]

    static let groups: [(title: String, sections: [AppSection])] = [
        ("Data",      [.storage, .datasets, .shares, .dataProtection]),
        ("Workloads", [.apps, .vms, .containers]),
        ("System",    [.network, .credentials, .services, .reporting, .system]),
        ("This App",  [.settings]),
    ]

    @ViewBuilder var screen: some View {
        switch self {
        case .dashboard:      DashboardView()
        case .storage:        StorageRootView(title: title, shown: [0, 1])
        case .datasets:       StorageRootView(title: title, shown: [2])
        case .shares:         SharesView()
        case .dataProtection: DataProtectionView()
        case .network:        NetworkView()
        case .credentials:    SystemView(title: title, shown: [2, 3])
        case .apps:           ServicesView(title: title, shown: [0])
        case .vms:            ServicesView(title: title, shown: [2])
        case .containers:     ServicesView(title: title, shown: [3])
        case .services:       ServicesView(title: title, shown: [1])
        case .reporting:      ReportingView()
        case .system:         SystemView(title: title, shown: [0, 1, 4, 5])
        case .settings:       SettingsView()
        }
    }
}

/// Which screen is showing, so that any part of the app can open another.
@Observable
final class Navigator {
    static let shared = Navigator()

    enum Place: Hashable {
        case section(AppSection)
        case browse
    }

    var place: Place = .section(.dashboard)
    var browsePath = NavigationPath()
    var showsActivity = false
    /// Set by `MainTabView`: whether there is a Browse tab or a full sidebar.
    @ObservationIgnored var hasBrowse = true

    func open(_ section: AppSection) {
        if hasBrowse && !AppSection.phoneTabs.contains(section) {
            browsePath = NavigationPath([section])
            place = .browse
        } else {
            place = .section(section)
        }
    }
}

/// Every section, for iPhone, where they do not all fit in the tab bar.
struct BrowseView: View {
    var body: some View {
        List {
            ForEach(AppSection.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.sections) { section in
                        NavigationLink(value: section) {
                            Label(section.title, systemImage: section.icon)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Browse")
        .activityButton()
        .navigationDestination(for: AppSection.self) { $0.screen }
    }
}
