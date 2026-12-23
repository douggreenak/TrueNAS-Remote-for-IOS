import Foundation
import SwiftUI

// MARK: - S.M.A.R.T.
enum SmartStatus: String {
    case passed  = "PASSED"
    case failed  = "FAILED"
    case unknown = "UNKNOWN"

    var color: Color {
        switch self {
        case .passed:  return .green
        case .failed:  return .red
        case .unknown: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .passed:  return "checkmark.seal.fill"
        case .failed:  return "xmark.seal.fill"
        case .unknown: return "questionmark.circle"
        }
    }
}

enum SmartTestType: String, CaseIterable {
    case short      = "SHORT"
    case long       = "LONG"
    case conveyance = "CONVEYANCE"
    case offline    = "OFFLINE"

    var label: String {
        switch self {
        case .short:      return "Short"
        case .long:       return "Long"
        case .conveyance: return "Conveyance"
        case .offline:    return "Offline"
        }
    }
}

struct SmartTestResult: Identifiable {
    let id: String
    let testType: SmartTestType
    let status: SmartStatus
    let remaining: Int    // percentage remaining when stopped
    let lifetime: Int     // power-on hours at time of test
    let description: String
    let date: Date?
}

/// What `disk.query` adds to the basics, most of which can be changed.
nonisolated struct DiskSettings: Equatable, Sendable {
    let identifier: String
    let type: String?
    let bus: String?
    let rotationRate: Int?
    var description: String
    /// Minutes, or "ALWAYS ON".
    var standby: String
    var powerManagement: String
    /// The drive can encrypt itself.
    var isSelfEncrypting = false

    static let standbyChoices = ["ALWAYS ON", "5", "10", "20", "30", "60", "120", "180", "240", "300", "330"]
    static let powerChoices = ["DISABLED", "1", "64", "127", "128", "192", "254"]

    static func standbyTitle(_ value: String) -> String {
        guard let minutes = Int(value) else { return "Never" }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    static func powerTitle(_ value: String) -> String {
        switch value {
        case "DISABLED": "Off"
        case "1":   "1: least power, may spin down"
        case "64":  "64: low power, may spin down"
        case "127": "127: some saving, may spin down"
        case "128": "128: least power, no spin down"
        case "192": "192: some saving, no spin down"
        case "254": "254: fastest"
        default:    value
        }
    }

    /// Only the values that differ from `old`.
    func changes(from old: DiskSettings) -> [String: String] {
        var data: [String: String] = [:]
        if description != old.description { data["description"] = description }
        if standby != old.standby { data["hddstandby"] = standby }
        if powerManagement != old.powerManagement { data["advpowermgmt"] = powerManagement }
        return data
    }
}

/// State of a self-encrypting drive.
nonisolated enum DriveLock: Equatable, Sendable {
    case notSetUp, locked, unlocked, other(String)

    init(_ status: String) {
        self = switch status {
        case "UNINITIALIZED": .notSetUp
        case "LOCKED":        .locked
        case "UNLOCKED":      .unlocked
        default:              .other(status)
        }
    }
    var title: String {
        switch self {
        case .notSetUp:  "Not set up"
        case .locked:    "Locked"
        case .unlocked:  "Unlocked"
        case .other(let status): status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

nonisolated enum WipeMode: String, CaseIterable, Identifiable, Sendable {
    case quick = "QUICK", zeros = "FULL", random = "FULL_RANDOM"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .quick:  "Quick"
        case .zeros:  "Full, with Zeros"
        case .random: "Full, with Random Data"
        }
    }
    var effect: String {
        switch self {
        case .quick:  "Erases the start and end of the disk, so it looks empty. Most data could still be recovered with special tools."
        case .zeros:  "Overwrites the whole disk with zeros. This can take many hours."
        case .random: "Overwrites the whole disk with random data. This can take many hours."
        }
    }
}

/// A disk as its pool sees it.
struct PoolMember {
    let guid: String
    let status: PoolStatus
}

// MARK: - Disk
struct Disk: Identifiable {
    let id: String              // device name, e.g. "sda"
    let serial: String
    let model: String
    let size: Int64             // bytes
    let temperature: Int?       // celsius
    let poolName: String?       // which pool it belongs to (nil = unused)
    let smartStatus: SmartStatus
    let readErrors: Int
    let writeErrors: Int
    let checksumErrors: Int
    var smartResults: [SmartTestResult]
    /// `nil` for a disk known only from its pool.
    var settings: DiskSettings?
    /// Its place in a pool, when it was read from one.
    var member: PoolMember?

    var temperatureDisplay: String {
        guard let t = temperature else { return "N/A" }
        return "\(t)°C"
    }

    var temperatureColor: Color {
        guard let t = temperature else { return .secondary }
        if t >= 55 { return .red }
        if t >= 45 { return .orange }
        return .primary
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal)
    }

    var totalErrors: Int { readErrors + writeErrors + checksumErrors }
}
