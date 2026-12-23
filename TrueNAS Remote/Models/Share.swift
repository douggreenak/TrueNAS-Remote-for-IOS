import Foundation
import SwiftUI

// MARK: - SMB Share
struct SMBShare: Identifiable {
    /// Everything the server knows about it, under the server's names.
    var settings: Draft

    var id: Int { Int(settings["id"].int ?? 0) }
    var name: String { settings.text("name") }
    var path: String { settings.text("path") }
    var enabled: Bool { settings["enabled"].bool ?? true }
    var comment: String { settings.text("comment") }
    var readOnly: Bool { settings.bool("readonly") }
    var browsable: Bool { settings["browsable"].bool ?? true }
    var guestOk: Bool { settings["options"].object?["guestok"]?.bool ?? false }
    var isLocked: Bool { settings.bool("locked") }

    /// What to send to turn `old` into `new`, or to create it when there is no `old`.
    /// The server replaces the options as a whole, so they are sent complete.
    static func changes(to new: Draft, from old: Draft?) -> Draft {
        var changes = old.map { new.changes(from: $0) } ?? new
        if changes.has("options") || changes.has("purpose") {
            var options = (new["options"].object ?? [:]).filter { $0.value != .null }
            options["purpose"] = new["purpose"]
            changes["purpose"] = new["purpose"]
            changes["options"] = .object(options)
        }
        return changes
    }
}

// MARK: - NFS Share
struct NFSShare: Identifiable {
    /// Everything the server knows about it, under the server's names.
    let settings: Draft

    var id: Int { Int(settings["id"].int ?? 0) }
    var path: String { settings.text("path") }
    var enabled: Bool { settings["enabled"].bool ?? true }
    var comment: String { settings.text("comment") }
    var networks: [String] { settings.strings("networks") }
    var hosts: [String] { settings.strings("hosts") }
    var mapallUser: String { settings.text("mapall_user") }
    var readOnly: Bool { settings.bool("ro") }
    var isLocked: Bool { settings.bool("locked") }

    var networksDisplay: String {
        networks.isEmpty && hosts.isEmpty ? "Everyone" : (networks + hosts).joined(separator: ", ")
    }
}

// MARK: - iSCSI Target
struct ISCSITarget: Identifiable {
    let id: Int
    let name: String
    let iqn: String          // e.g. "iqn.2005-10.org.freenas.ctl:target1"
    let alias: String
    var mode: String         // iSCSI, FC, or Both
    var groups: [ISCSITargetGroup]
}

struct ISCSITargetGroup: Identifiable {
    let id: Int
    let portal: Int
    let initiator: Int?
    let authType: String     // None, CHAP, Mutual CHAP
}

// MARK: - iSCSI Extent
struct ISCSIExtent: Identifiable {
    let id: Int
    let name: String
    let type: String         // DISK or FILE
    let path: String
    let size: Int64
    var enabled: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .binary)
    }
}
