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

    /// For example "25.10.3"; empty until known.
    private(set) var version = ""

    /// Checked against the 25.10 and 27.0 middleware source. Older releases lack
    /// methods the app relies on, or take them differently.
    /// Whether the server is at least TrueNAS `major`. False while its version is unknown.
    func isAtLeast(_ major: Int) -> Bool {
        version.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }.map { $0 >= major } ?? false
    }

    nonisolated static func isSupported(version: String) -> Bool {
        let parts = version.split(whereSeparator: { !$0.isNumber }).prefix(2).compactMap { Int($0) }
        guard parts.count == 2 else { return true }     // unknown: say nothing
        return (parts[0], parts[1]) >= (25, 10)
    }

    nonisolated private struct Me: Decodable {
        struct Privilege: Decodable { let roles: [String] }
        let pwName: String
        let privilege: Privilege
    }

    func refresh() async {
        let network = TrueNASNetworkManager.shared
        version = (try? await network.call(method: "system.version_short", as: String.self)) ?? version
        guard let me = try? await network.call(method: "auth.me", as: Me.self) else { return }
        username = me.pwName
        roles = Set(me.privilege.roles)
    }

    /// Call when switching servers: another server's roles must not apply.
    func reset() {
        username = ""
        version = ""
        roles = nil
    }

    /// Roles, any one of which permits `method`. Taken from middleware 27.0.
    nonisolated static func rolesPermitting(_ method: String, service: String? = nil) -> Set<String> {
        // Each of these also has a narrower role of its own.
        if method.hasPrefix("iscsi.") {
            let part = ["portal": "PORTAL", "initiator": "INITIATOR", "auth": "AUTH", "target": "TARGET", "extent": "EXTENT",
                        "targetextent": "TARGETEXTENT", "global": "GLOBAL"][method.split(separator: ".")[1]] ?? ""
            return ["SHARING_ISCSI_WRITE", "SHARING_ISCSI_\(part)_WRITE"]
        }
        if method.hasPrefix("sharing.webshare.") || method.hasPrefix("webshare.") { return ["SHARING_WEBSHARE_WRITE"] }
        if method.hasPrefix("sharing.s3.") || method.hasPrefix("s3.") { return ["SHARING_S3_WRITE"] }
        if method == "truesearch.query" { return ["READONLY_ADMIN"] }
        if method == "user.renew_2fa_secret" { return ["FULL_ADMIN"] }
        if method.hasPrefix("user.") || method.hasPrefix("group.") { return ["ACCOUNT_WRITE"] }
        if method.hasPrefix("directoryservices.") || method.hasPrefix("kerberos.") || method.hasPrefix("idmap.") { return ["DIRECTORY_SERVICE_WRITE"] }
        if method.hasPrefix("interface.") || method.hasPrefix("staticroute.") { return ["NETWORK_INTERFACE_WRITE"] }
        if method.hasPrefix("network.configuration.") { return ["NETWORK_GENERAL_WRITE"] }
        if method.hasPrefix("system.ntpserver.") { return ["NETWORK_GENERAL_WRITE"] }
        if method.hasPrefix("cronjob.") || method.hasPrefix("initshutdownscript.") { return ["SYSTEM_CRON_WRITE"] }
        if method.hasPrefix("tunable.") { return ["SYSTEM_TUNABLE_WRITE"] }
        if method.hasPrefix("alertservice.") || method.hasPrefix("alertclasses.") { return ["ALERT_WRITE"] }
        if method == "audit.export" { return ["SYSTEM_AUDIT_READ"] }
        if method.hasPrefix("audit.") { return ["SYSTEM_AUDIT_WRITE"] }
        if method.hasPrefix("certificate.") { return ["CERTIFICATE_WRITE"] }
        if method.hasPrefix("acme.dns.authenticator.") { return ["NETWORK_INTERFACE_WRITE"] }
        if method.hasPrefix("reporting.") { return ["REPORTING_WRITE"] }
        if method.hasPrefix("tn_connect.") { return ["TRUENAS_CONNECT_WRITE"] }
        if method.hasPrefix("truecommand.") { return ["TRUECOMMAND_WRITE"] }
        if method == "support.new_ticket" { return ["SUPPORT_WRITE", "READONLY_ADMIN"] }
        if method.hasPrefix("support.") { return ["SUPPORT_WRITE"] }
        if method.hasPrefix("ipmi.") { return ["IPMI_WRITE"] }
        if method.hasPrefix("vm.device.") { return ["VM_DEVICE_WRITE"] }
        if method.hasPrefix("vm.") { return ["VM_WRITE"] }
        if method.hasPrefix("container.device.") { return ["CONTAINER_DEVICE_WRITE"] }
        if method.hasPrefix("container.") { return ["CONTAINER_WRITE"] }
        if method.hasPrefix("lxc.") { return ["LXC_CONFIG_WRITE"] }
        if method.hasPrefix("app.") { return ["APPS_WRITE"] }
        if method.hasPrefix("docker.") { return ["DOCKER_WRITE"] }
        if method.hasPrefix("catalog.") { return ["CATALOG_WRITE"] }
        if method.hasPrefix("cloudsync.") { return ["CLOUD_SYNC_WRITE"] }
        if method.hasPrefix("cloud_backup.") { return ["CLOUD_BACKUP_WRITE"] }
        if method.hasPrefix("keychaincredential.") { return ["KEYCHAIN_CREDENTIAL_WRITE"] }
        if method.hasPrefix("privilege.") { return ["PRIVILEGE_WRITE"] }
        if method.hasPrefix("api_key.") { return ["API_KEY_WRITE"] }
        if method.hasPrefix("nvmet.") { return ["SHARING_NVME_TARGET_WRITE"] }
        switch method {
        case "service.control", "service.update":
            let sharing = ["cifs": "SHARING_SMB_WRITE", "nfs": "SHARING_NFS_WRITE",
                           "iscsitarget": "SHARING_ISCSI_WRITE", "ftp": "SHARING_FTP_WRITE",
                           "nvmet": "SHARING_NVME_TARGET_WRITE", "s3": "SHARING_S3_WRITE", "webshare": "SHARING_WEBSHARE_WRITE"]
            return Set(["SERVICE_WRITE", service.flatMap { sharing[$0] }].compactMap { $0 })
        case "sharing.smb.create", "sharing.smb.update", "sharing.smb.delete", "sharing.smb.setacl",
             "smb.update":                return ["SHARING_SMB_WRITE"]
        case "sharing.nfs.create", "sharing.nfs.update", "sharing.nfs.delete",
             "nfs.update":                return ["SHARING_NFS_WRITE"]
        case "nfs.get_nfs3_clients":      return ["READONLY_ADMIN", "SHARING_NFS_WRITE"]
        case "pool.export", "pool.import_pool", "pool.replace", "pool.offline", "pool.online", "pool.detach",
             "pool.attach", "pool.remove", "pool.expand", "pool.upgrade", "pool.update", "pool.create", "pool.reimport",
             "pool.prefetch",
             "pool.scrub.scrub",
             "pool.resilver.update":      return ["POOL_WRITE"]
        case "pool.scrub.create", "pool.scrub.update",
             "pool.scrub.delete":         return ["POOL_SCRUB_WRITE"]
        case "filesystem.mkdir":          return ["FILESYSTEM_DATA_WRITE"]
        case "filesystem.setacl",
             "filesystem.setperm":        return ["FILESYSTEM_ATTRS_WRITE"]
        case "disk.update", "disk.wipe", "disk.setup_sed", "disk.unlock_sed",
             "disk.reset_sed":            return ["DISK_WRITE"]
        case "pool.dataset.create", "pool.dataset.update", "pool.dataset.set_quota",
             "pool.dataset.lock", "pool.dataset.unlock", "pool.dataset.change_key",
             "pool.dataset.export_key", "zfs.tier.dataset_set_tier", "zfs.tier.rewrite_job_cancel",
             "pool.dataset.inherit_parent_encryption_properties":
                                          return ["DATASET_WRITE"]
        case "pool.dataset.delete":       return ["DATASET_DELETE"]
        case "pool.snapshot.clone":       return ["SNAPSHOT_WRITE", "DATASET_WRITE"]
        case "pool.snapshot.create", "pool.snapshot.hold",
             "pool.snapshot.rename":      return ["SNAPSHOT_WRITE"]
        case "pool.snapshot.delete":      return ["SNAPSHOT_DELETE"]
        case "pool.snapshot.rollback":    return ["SNAPSHOT_WRITE", "POOL_WRITE"]
        case "pool.snapshottask.run",
             "pool.snapshottask.create", "pool.snapshottask.update", "pool.snapshottask.delete",
             "rsynctask.create", "rsynctask.update", "rsynctask.delete",
             "vmware.create", "vmware.update", "vmware.delete",
             "rsynctask.run":             return ["SNAPSHOT_TASK_WRITE"]
        case "replication.create", "replication.update", "replication.delete",
             "replication.run":           return ["REPLICATION_TASK_WRITE"]
        case "cloudsync.sync":            return ["CLOUD_SYNC_WRITE"]
        case "alert.dismiss",
             "alert.restore":             return ["ALERT_LIST_WRITE"]
        case "boot.environment.activate", "boot.scrub", "boot.set_scrub_interval":
                                          return ["BOOT_ENV_WRITE"]
        case "boot.attach", "boot.replace", "boot.detach":
                                          return ["DISK_WRITE"]
        case "update.run", "update.update": return ["SYSTEM_UPDATE_WRITE"]
        case "system.general.update":     return ["SYSTEM_GENERAL_WRITE"]
        case "system.advanced.update", "system.advanced.update_gpu_pci_ids":
                                          return ["SYSTEM_ADVANCED_WRITE"]
        case "ftp.update":                return ["SHARING_FTP_WRITE"]
        case "ssh.update":                return ["SSH_WRITE"]
        case "snmp.update", "ups.update": return ["SYSTEM_GENERAL_WRITE"]
        case "mail.update":               return ["ALERT_WRITE"]
        case "mail.send":                 return ["MAIL_WRITE"]
        case "kmip.update":               return ["KMIP_WRITE"]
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

private struct VersionNotice: ViewModifier {
    let isEnabled: Bool
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            let version = AccountAccess.shared.version
            if isEnabled && !AccountAccess.isSupported(version: version) {
                Label("TrueNAS \(version) is older than this app supports (25.10). Some things may not work.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 12).padding(.bottom, 6)
            }
        }
    }
}

extension View {
    func versionNotice(if isEnabled: Bool) -> some View { modifier(VersionNotice(isEnabled: isEnabled)) }

    /// Disables a control the account is not permitted to use.
    func requires(_ method: String, service: String? = nil) -> some View {
        disabled(!AccountAccess.shared.allows(method, service: service))
    }

    /// Says why controls on this screen are disabled.
    func accessNotice(_ methods: String...) -> some View {
        modifier(AccessNotice(methods: methods))
    }
}
