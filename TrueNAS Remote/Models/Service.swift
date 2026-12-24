import Foundation
import SwiftUI

// MARK: - State
enum ServiceState: String, Decodable {
    case running = "RUNNING"
    case stopped = "STOPPED"
    case unknown = "UNKNOWN"

    var isRunning: Bool { self == .running }

    var label: String { rawValue.capitalized }

    var icon: String { isRunning ? "circle.fill" : "circle" }
}

// MARK: - System Service
struct SystemService: Identifiable {
    let id: Int
    let name: String            // internal name e.g. "cifs"
    let displayName: String     // human name e.g. "SMB"
    var state: ServiceState
    var startOnBoot: Bool
    /// Red only when it should be running: most services are off on purpose.
    var color: Color { state.isRunning ? .green : startOnBoot ? .red : .secondary }
    /// Where its settings are, such as "smb" for `smb.update`.
    var settingsName: String { ["cifs": "smb", "iscsitarget": "iscsi.global", "nvmet": "nvmet.global"][name] ?? name }

    nonisolated static let wellKnown: [String: String] = [
        "cifs":        "SMB",
        "nfs":         "NFS",
        "ssh":         "SSH",
        "ftp":         "FTP",
        "iscsitarget": "iSCSI",
        "nvmet":       "NVMe-oF",
        "smart":       "S.M.A.R.T.",
        "snmp":        "SNMP",
        "ups":         "UPS",
        "rsyncd":      "Rsyncd",
        "ntp":         "NTP",
        "s3":          "S3",
        "lldp":        "LLDP",
        "webdav":      "WebDAV",
        "webshare":    "WebShare",
        "netdata":     "Netdata"
    ]
}
