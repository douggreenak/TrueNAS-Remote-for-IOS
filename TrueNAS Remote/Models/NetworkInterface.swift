import Foundation
import SwiftUI

// MARK: - Interface Type
enum InterfaceType: String, Decodable {
    case physical = "PHYSICAL"
    case vlan     = "VLAN"
    case bridge   = "BRIDGE"
    case lag      = "LINK_AGGREGATION"
    case unknown  = "UNKNOWN"

    var label: String {
        switch self {
        case .physical: return "Physical"
        case .vlan:     return "VLAN"
        case .bridge:   return "Bridge"
        case .lag:      return "LAG"
        case .unknown:  return "Unknown"
        }
    }

    var icon: String {
        switch self {
        case .physical: return "cable.connector"
        case .vlan:     return "tag.fill"
        case .bridge:   return "arrow.triangle.branch"
        case .lag:      return "link"
        case .unknown:  return "questionmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .physical: return .blue
        case .vlan:     return .purple
        case .bridge:   return .orange
        case .lag:      return .teal
        case .unknown:  return .secondary
        }
    }
}

// MARK: - Traffic Sample (for sparkline)
struct TrafficSample: Identifiable {
    let id = UUID()
    let time: Date
    let inBytes: Double    // bytes/sec
    let outBytes: Double   // bytes/sec
}

// MARK: - Network Interface
struct NetworkInterface: Identifiable {
    let id: String           // e.g. "eno1"
    let name: String
    let type: InterfaceType
    var linkState: Bool      // true = up
    var ipv4Addresses: [String]
    var ipv6Addresses: [String]
    var macAddress: String
    var mtu: Int
    var speed: Int?          // Mbps
    var dhcp: Bool
    var hasCounters: Bool    // false when the server does not report byte totals
    var inBytes: Int64       // total bytes received
    var outBytes: Int64      // total bytes sent
    var inBytesPerSec: Double
    var outBytesPerSec: Double
    var hasRateSample: Bool = false   // false until a second fetch lets us compute a real delta
    var trafficHistory: [TrafficSample]

    var primaryIP: String { ipv4Addresses.first ?? ipv6Addresses.first ?? "—" }
    var speedLabel: String { speed.map { "\($0) Mbps" } ?? "—" }

    /// Bytes a second, written in bits as network speeds are.
    static func rate(_ bytesPerSecond: Double) -> String {
        let megabits = bytesPerSecond * 8 / 1_000_000
        if megabits >= 1000 { return String(format: "%.1f Gb/s", megabits / 1000) }
        if megabits >= 10 { return String(format: "%.0f Mb/s", megabits) }
        return megabits >= 0.1 ? String(format: "%.1f Mb/s", megabits) : String(format: "%.0f kb/s", megabits * 1000)
    }
}

// MARK: - Network Global Config
struct NetworkConfig {
    var hostname: String
    var domain: String
    var ipv4Gateway: String
    var ipv6Gateway: String
    var nameservers: [String]
    var httpProxy: String
    var outboundInterface: String
}

// MARK: - Static Route
struct StaticRoute: Identifiable {
    let id: Int
    let destination: String
    let gateway: String
    let description: String
}
