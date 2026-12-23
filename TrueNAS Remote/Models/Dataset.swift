import Foundation
import SwiftUI

// MARK: - Dataset Type
enum DatasetType: String, Decodable {
    case filesystem = "FILESYSTEM"
    case volume     = "VOLUME"

    var label: String { self == .filesystem ? "Dataset" : "Zvol" }
    var icon: String  { self == .filesystem ? "folder.fill" : "cylinder.fill" }
}

// MARK: - Encryption Status
enum EncryptionStatus {
    case unencrypted
    case encrypted(locked: Bool)

    var isEncrypted: Bool {
        if case .encrypted = self { return true }
        return false
    }

    var isLocked: Bool {
        if case .encrypted(let locked) = self { return locked }
        return false
    }

    var label: String {
        switch self {
        case .unencrypted:            return "Unencrypted"
        case .encrypted(let locked):  return locked ? "Locked" : "Encrypted"
        }
    }

    var icon: String {
        switch self {
        case .unencrypted:            return "lock.open"
        case .encrypted(let locked):  return locked ? "lock.fill" : "lock.open.fill"
        }
    }

    var color: Color {
        switch self {
        case .unencrypted:            return .secondary
        case .encrypted(let locked):  return locked ? .red : .green
        }
    }
}

/// What opens an encrypted dataset. Never stored or logged by the app.
nonisolated enum DatasetSecret: Equatable, Sendable {
    case passphrase(String)
    /// 64 hexadecimal digits.
    case key(String)
    /// Lets the server make a key and keep it.
    case generated

    var parameters: [String: any Sendable] {
        switch self {
        case .passphrase(let text): ["passphrase": text]
        case .key(let text):        ["key": text]
        case .generated:            ["generate_key": true]
        }
    }

    static func isKey(_ text: String) -> Bool { text.count == 64 && text.allSatisfy(\.isHexDigit) }
}

// MARK: - Dataset
struct Dataset: Identifiable {
    let id: String              // full path e.g. "tank/media/movies"
    let name: String            // leaf name e.g. "movies"
    let pool: String
    let type: DatasetType
    let usedBytes: Int64
    let availableBytes: Int64
    let referencedBytes: Int64
    let compressionRatio: Double
    let deduplicationRatio: Double
    let encryption: EncryptionStatus
    /// The dataset whose key this one uses: itself, or one above it.
    var encryptionRoot: String?
    var usesPassphrase = false
    var snapshotCount: Int
    var children: [Dataset]
    var comments: String
    /// Settings by the server's name for them, such as "compression".
    var options: [String: DatasetOption] = [:]
    /// `nil` unless the server and the pool support tiers.
    var tier: DatasetTier?

    var formattedUsed:      String { fmt(usedBytes) }
    var formattedAvailable: String { fmt(availableBytes) }

    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }

    var isEncryptionRoot: Bool { encryptionRoot == id }

    var depth: Int { id.components(separatedBy: "/").count - 1 }
}

// MARK: - Tier
/// Whether new files go to the pool's disks or to its fast metadata devices.
nonisolated struct DatasetTier: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, CaseIterable, Identifiable, Sendable {
        case regular = "REGULAR", performance = "PERFORMANCE"
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }
    struct Move: Decodable, Equatable, Sendable {
        let tierJobId: String
        let status: String
        var isActive: Bool { status == "RUNNING" || status == "QUEUED" }
    }
    let tierType: Kind
    let tierJob: Move?
}

// MARK: - Settings
nonisolated struct DatasetOption: Decodable {
    let value: String?
    let source: String?
    let number: Int64?

    /// Set here rather than taken from the parent.
    var isLocal: Bool { source == "LOCAL" || source == "RECEIVED" }

    private enum CodingKeys: String, CodingKey { case value, source, parsed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value  = try? c.decode(String.self, forKey: .value)
        source = (try? c.decode(String.self, forKey: .source))?.uppercased()
        number = try? c.decode(Int64.self, forKey: .parsed)
    }
}

/// How much of a dataset one user or group uses, and may use. Zero means no limit.
struct AccountQuota: Identifiable {
    enum Kind: String {
        case user = "USER", group = "GROUP"
        var title: String { self == .user ? "User" : "Group" }
        var plural: String { self == .user ? "users" : "groups" }
    }
    let xid: Int
    let name: String?
    let usedBytes: Int64
    let quota: Int64
    let objectsUsed: Int64
    let objectQuota: Int64
    var id: Int { xid }
    var title: String { name ?? "ID \(xid)" }
}

// MARK: - Snapshot
struct Snapshot: Identifiable {
    let id: String          // full snapshot name e.g. "tank/media@auto-2024-01-01"
    let dataset: String     // dataset path
    let name: String        // snapshot name part e.g. "auto-2024-01-01"
    let created: Date
    let referencedBytes: Int64
    let usedBytes: Int64
    var holdCount: Int

    var formattedReferenced: String {
        ByteCountFormatter.string(fromByteCount: referencedBytes, countStyle: .binary)
    }

    var formattedUsed: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .binary)
    }
}

extension Dataset {
    /// The names of every dataset or zvol in the tree that is not locked.
    static func unlockedNames(in all: [Dataset], of type: DatasetType) -> [String] {
        var found: [String] = []
        for dataset in all {
            if dataset.encryption.isLocked { continue }
            if dataset.type == type { found.append(dataset.id) }
            found += unlockedNames(in: dataset.children, of: type)
        }
        return found
    }
}
