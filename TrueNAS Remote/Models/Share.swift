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

// MARK: - iSCSI
struct ISCSITarget: Identifiable {
    let settings: Draft
    var id: Int { Int(settings["id"].int ?? 0) }
    var name: String { settings.text("name") }
    var alias: String { settings.text("alias") }
}

struct ISCSIExtent: Identifiable {
    let settings: Draft
    var id: Int { Int(settings["id"].int ?? 0) }
    var name: String { settings.text("name") }
    /// DISK (a zvol) or FILE.
    var type: String { settings.text("type") }
    var path: String { settings["path"].string ?? settings.text("disk") }
    /// Known only for files. The server reports it as text or number.
    var size: Int64 { Int64(settings.text("filesize")) ?? 0 }
    var enabled: Bool { settings["enabled"].bool ?? true }

    var formattedSize: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .binary) }
}
