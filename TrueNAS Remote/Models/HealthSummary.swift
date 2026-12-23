import SwiftUI

/// The state of the server in one line, and what is wrong with it.
struct HealthSummary {
    enum Level: Int, Comparable {
        case healthy, unknown, warning, critical
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var color: Color {
            switch self {
            case .healthy:  .green
            case .unknown:  .secondary
            case .warning:  .orange
            case .critical: .red
            }
        }
        var icon: String {
            switch self {
            case .healthy:  "checkmark.seal.fill"
            case .unknown:  "questionmark.circle.fill"
            case .warning:  "exclamationmark.triangle.fill"
            case .critical: "xmark.octagon.fill"
            }
        }
    }

    enum Destination: Hashable { case storage, alerts }

    struct Issue: Identifiable {
        let id: String
        let text: String
        let level: Level
        let destination: Destination
    }

    let issues: [Issue]

    var level: Level { issues.map(\.level).max() ?? .healthy }

    var title: String {
        switch level {
        case .healthy:  "Everything looks healthy"
        case .unknown:  "Health could not be checked"
        case .warning:  "Needs attention"
        case .critical: "Problem found"
        }
    }

    /// `nil` pools or alerts means they could not be loaded.
    init(pools: [StoragePool]?, alerts: [TrueNASAlert]?) {
        var issues: [Issue] = []
        for pool in pools ?? [] {
            if !pool.status.isHealthy {
                issues.append(Issue(id: "pool.\(pool.id)", text: "\(pool.name) is \(pool.status.label.lowercased())",
                                    level: pool.status == .degraded || pool.status == .unknown ? .warning : .critical,
                                    destination: .storage))
            }
            if pool.usedFraction >= 0.9 {
                issues.append(Issue(id: "full.\(pool.id)", text: "\(pool.name) is \(Int(pool.usedFraction * 100))% full",
                                    level: .warning, destination: .storage))
            }
        }
        if pools == nil {
            issues.append(Issue(id: "pools", text: "Pools could not be loaded", level: .unknown, destination: .storage))
        }
        let active = (alerts ?? []).filter { !$0.dismissed }
        let critical = active.filter { $0.level == .critical || $0.level == .error }.count
        let warnings = active.filter { $0.level == .warning }.count
        if critical > 0 {
            issues.append(Issue(id: "critical", text: "\(critical) critical alert\(critical == 1 ? "" : "s")",
                                level: .critical, destination: .alerts))
        }
        if warnings > 0 {
            issues.append(Issue(id: "warnings", text: "\(warnings) warning\(warnings == 1 ? "" : "s")",
                                level: .warning, destination: .alerts))
        }
        if alerts == nil {
            issues.append(Issue(id: "alerts", text: "Alerts could not be loaded", level: .unknown, destination: .alerts))
        }
        self.issues = issues.sorted { $0.level > $1.level }
    }
}

/// The cards below the health summary, in their default order.
enum DashboardCard: String, CaseIterable, Identifiable {
    case alerts, system, usage, pools, network, temperature

    var id: Self { self }

    var title: String {
        switch self {
        case .alerts:      "Alerts"
        case .system:      "System"
        case .usage:       "CPU and Memory"
        case .pools:       "Storage Pools"
        case .network:     "Network"
        case .temperature: "CPU Temperature"
        }
    }

    var icon: String {
        switch self {
        case .alerts:      "bell.fill"
        case .system:      "server.rack"
        case .usage:       "cpu"
        case .pools:       "externaldrive.fill"
        case .network:     "network"
        case .temperature: "thermometer.medium"
        }
    }

    /// The saved order, less anything unknown, plus any card added since it was saved.
    static func order(saved: [String]) -> [DashboardCard] {
        var cards: [DashboardCard] = []
        for card in saved.compactMap(DashboardCard.init) where !cards.contains(card) { cards.append(card) }
        return cards + allCases.filter { !cards.contains($0) }
    }
}
