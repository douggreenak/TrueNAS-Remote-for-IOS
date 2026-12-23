import Foundation
import SwiftUI

// MARK: - Shared run status
enum TaskRunStatus: String {
    case success    = "SUCCESS"
    case failed     = "FAILED"
    case running    = "RUNNING"
    case pending    = "PENDING"
    case hold       = "HOLD"
    case unknown    = "UNKNOWN"

    /// Jobs report SUCCESS/FAILED; replication reports FINISHED/ERROR.
    nonisolated init(server: String?) {
        self = switch server {
        case "FINISHED": .success
        case "ERROR", "ABORTED": .failed
        case "WAITING": .pending
        default: TaskRunStatus(rawValue: server ?? "") ?? .unknown
        }
    }

    var color: Color {
        switch self {
        case .success:  return .green
        case .failed:   return .red
        case .running:  return .blue
        case .pending:  return .orange
        case .hold:     return .secondary
        case .unknown:  return .secondary
        }
    }

    var icon: String {
        switch self {
        case .success:  return "checkmark.circle.fill"
        case .failed:   return "xmark.circle.fill"
        case .running:  return "arrow.clockwise.circle.fill"
        case .pending:  return "clock.fill"
        default:        return "questionmark.circle"
        }
    }

    var label: String { rawValue.capitalized }
}

// MARK: - Snapshot Task
struct SnapshotTask: Identifiable {
    let id: Int
    let dataset: String
    let recursive: Bool
    let lifetime: String         // e.g. "2 WEEKS"
    let schedule: String         // human-readable cron
    var enabled: Bool
    var lastRunStatus: TaskRunStatus
    var lastRun: Date?
}

// MARK: - Replication Task
struct ReplicationTask: Identifiable {
    let id: Int
    let name: String
    let sourcePath: String
    let targetPath: String
    let direction: String        // PUSH or PULL
    let transport: String        // SSH, LOCAL, NETCAT
    let schedule: String
    var enabled: Bool
    var lastRunStatus: TaskRunStatus
    var lastRun: Date?
    var progress: Double?        // 0-1 when running
    var jobId: Int?
}

// MARK: - Cloud Sync Task
struct CloudSyncTask: Identifiable {
    let id: Int
    let description: String
    let direction: String        // PUSH or PULL
    let path: String
    let provider: String
    let schedule: String
    var enabled: Bool
    var lastRunStatus: TaskRunStatus
    var lastRun: Date?
    var bytesTransferred: Int64?

    var directionLabel: String { direction == "PUSH" ? "↑ Push" : "↓ Pull" }
    var directionIcon:  String { direction == "PUSH" ? "icloud.and.arrow.up.fill" : "icloud.and.arrow.down.fill" }
}

// MARK: - Rsync Task
struct RsyncTask: Identifiable {
    let id: Int
    let path: String
    let remoteHost: String
    let remotePort: Int
    let remotePath: String
    let direction: String
    let schedule: String
    var enabled: Bool
    var lastRunStatus: TaskRunStatus
    var lastRun: Date?
}

// MARK: - Scrub Task
struct ScrubTask: Identifiable {
    let id: Int
    let poolName: String
    let schedule: String
    var enabled: Bool
    var threshold: Int           // days since last scrub to skip
    var lastRun: Date?
    var lastRunDuration: TimeInterval?
    var lastRunStatus: TaskRunStatus
    var isRunning: Bool
    var progress: Double?        // 0-1 when running
}
