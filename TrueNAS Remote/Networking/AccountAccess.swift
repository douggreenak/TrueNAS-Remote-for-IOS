import Foundation
import Observation
import SwiftUI

/// What the signed-in account may do, from the roles `auth.me` reports. The server
/// lists included roles too, so a plain lookup is enough. The server still enforces
/// permissions; this only avoids offering actions that would be refused.
@Observable
final class AccountAccess {
    static let shared = AccountAccess()

    private(set) var username = ""
    /// `nil` until known, or if it could not be read. Everything is then offered.
    private(set) var roles: Set<String>?

    nonisolated private struct Me: Decodable {
        struct Privilege: Decodable { let roles: [String] }
        let pwName: String
        let privilege: Privilege
    }

    func refresh() async {
        guard let me = try? await TrueNASNetworkManager.shared.call(method: "auth.me", as: Me.self) else { return }
        username = me.pwName
        roles = Set(me.privilege.roles)
    }

    /// Call when switching servers: another server's roles must not apply.
    func reset() {
        username = ""
        roles = nil
    }

    /// Roles, any one of which permits `method`. Taken from middleware 27.0.
    nonisolated static func rolesPermitting(_ method: String, service: String? = nil) -> Set<String> {
        switch method {
        case "service.control":
            let sharing = ["cifs": "SHARING_SMB_WRITE", "nfs": "SHARING_NFS_WRITE",
                           "iscsitarget": "SHARING_ISCSI_WRITE", "ftp": "SHARING_FTP_WRITE",
                           "nvmet": "SHARING_NVME_TARGET_WRITE", "s3": "SHARING_S3_WRITE"]
            return Set(["SERVICE_WRITE", service.flatMap { sharing[$0] }].compactMap { $0 })
        case "app.start":                 return ["APPS_WRITE"]
        case "vm.start":                  return ["VM_WRITE"]
        case "sharing.smb.update":        return ["SHARING_SMB_WRITE"]
        case "pool.scrub.scrub":          return ["POOL_WRITE"]
        case "pool.snapshot.create":      return ["SNAPSHOT_WRITE"]
        case "pool.snapshot.delete":      return ["SNAPSHOT_DELETE"]
        case "pool.snapshot.rollback":    return ["SNAPSHOT_WRITE", "POOL_WRITE"]
        case "pool.snapshottask.run",
             "rsynctask.run":             return ["SNAPSHOT_TASK_WRITE"]
        case "replication.run":           return ["REPLICATION_TASK_WRITE"]
        case "cloudsync.sync":            return ["CLOUD_SYNC_WRITE"]
        case "alert.dismiss":             return ["ALERT_LIST_WRITE"]
        case "boot.environment.activate": return ["BOOT_ENV_WRITE"]
        default:                          return []
        }
    }

    func allows(_ method: String, service: String? = nil) -> Bool {
        guard let roles else { return true }
        return roles.contains("FULL_ADMIN")
            || !roles.isDisjoint(with: Self.rolesPermitting(method, service: service))
    }
}

private struct AccessNotice: ViewModifier {
    let methods: [String]

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if methods.contains(where: { !AccountAccess.shared.allows($0) }) {
                Label("Some actions are unavailable: \(AccountAccess.shared.username) does not have permission.",
                      systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal, 12).padding(.bottom, 6)
                    .accessibilityIdentifier("accessNotice")
            }
        }
    }
}

extension View {
    /// Disables a control the account is not permitted to use.
    func requires(_ method: String, service: String? = nil) -> some View {
        disabled(!AccountAccess.shared.allows(method, service: service))
    }

    /// Says why controls on this screen are disabled.
    func accessNotice(_ methods: String...) -> some View {
        modifier(AccessNotice(methods: methods))
    }
}
