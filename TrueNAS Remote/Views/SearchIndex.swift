import SwiftUI

/// Somewhere search can lead: a section, or one tab of it.
struct SearchEntry: Identifiable, Hashable {
    let title: String
    let section: AppSection
    /// Position in the screen's own list of tabs.
    var tab: Int?
    /// Other words people use for it.
    var keywords = ""
    /// The first TrueNAS version that has it, if not all do.
    var since: Int?

    var id: String { "\(section.rawValue).\(title)" }

    static let all: [SearchEntry] = [
        .init(title: "Dashboard", section: .dashboard, keywords: "home overview cpu memory ram uptime temperature"),
        .init(title: "Pools", section: .storage, tab: 0, keywords: "zfs vdev raid scrub capacity"),
        .init(title: "Disks", section: .storage, tab: 1, keywords: "drives hdd ssd nvme smart temperature serial wipe erase standby spin down"),
        .init(title: "Datasets", section: .datasets, keywords: "zvol snapshots quota encryption folders"),
        .init(title: "SMB Shares", section: .shares, tab: 0, keywords: "windows cifs samba time machine sessions connected workgroup netbios"),
        .init(title: "NFS Exports", section: .shares, tab: 1, keywords: "unix linux shares clients mounts nfsv4 kerberos"),
        .init(title: "iSCSI", section: .shares, tab: 2, keywords: "targets extents block shares portals initiators chap sessions iqn lun"),
        .init(title: "NVMe-oF", section: .shares, tab: 3, keywords: "nvme over fabrics subsystems namespaces ports hosts nqn tcp rdma"),
        .init(title: "WebShare", section: .shares, tab: 4, keywords: "browser web files passkey mcp find files", since: 27),
        .init(title: "S3", section: .shares, tab: 5, keywords: "buckets object storage access keys minio versioning", since: 27),
        .init(title: "Snapshot Tasks", section: .dataProtection, tab: 0, keywords: "periodic schedule backup"),
        .init(title: "Replication", section: .dataProtection, tab: 1, keywords: "backup remote ssh tasks"),
        .init(title: "Cloud Sync", section: .dataProtection, tab: 2, keywords: "backup s3 b2 google drive tasks"),
        .init(title: "Rsync", section: .dataProtection, tab: 3, keywords: "backup copy tasks"),
        .init(title: "Scrub Schedules", section: .dataProtection, tab: 4, keywords: "pool tasks resilver priority"),
        .init(title: "VMware Snapshots", section: .dataProtection, tab: 5, keywords: "vmware esxi vcenter vsphere datastore"),
        .init(title: "TrueCloud Backup", section: .dataProtection, tab: 6, keywords: "storj restic cloud backup restore"),
        .init(title: "Interfaces", section: .network, tab: 0, keywords: "ip address ethernet vlan bridge lag bond mac mtu dhcp traffic"),
        .init(title: "Network Configuration", section: .network, tab: 1, keywords: "hostname domain dns nameservers gateway proxy hosts mdns netbios"),
        .init(title: "Static Routes", section: .network, tab: 2, keywords: "gateway routing"),
        .init(title: "IPMI", section: .network, tab: 3, keywords: "bmc ilo idrac management processor sel event log chassis light"),
        .init(title: "Users and Groups", section: .credentials, tab: 2, keywords: "accounts passwords shell sudo permissions privileges roles api keys two-factor 2fa ssh"),
        .init(title: "Certificates", section: .credentials, tab: 3, keywords: "tls ssl https ca expiry"),
        .init(title: "Directory Services", section: .credentials, tab: 6, keywords: "active directory ad ldap ipa freeipa kerberos domain join realm keytab idmap"),
        .init(title: "SSH Connections", section: .credentials, tab: 7, keywords: "ssh keypair key pair public private host replication keychain"),
        .init(title: "Cloud Credentials", section: .credentials, tab: 8, keywords: "s3 b2 storj dropbox google drive onedrive azure backblaze account"),
        .init(title: "Apps", section: .apps, keywords: "docker applications catalog plex update install custom compose yaml images registry logs"),
        .init(title: "Virtual Machines", section: .vms, keywords: "vm kvm guest windows iso display create"),
        .init(title: "Containers", section: .containers, keywords: "lxc instances incus jail images create"),
        .init(title: "Services", section: .services, keywords: "ssh ftp ups snmp smb nfs start on boot daemon"),
        .init(title: "Files", section: .files, keywords: "browse upload download folder path"),
        .init(title: "Shell", section: .shell, keywords: "terminal console command line ssh"),
        .init(title: "Reporting", section: .reporting, keywords: "graphs charts cpu load memory network disk arc temperature history"),
        .init(title: "Alerts", section: .system, tab: 0, keywords: "warnings critical notifications"),
        .init(title: "Boot Environments", section: .system, tab: 1, keywords: "rollback upgrade activate"),
        .init(title: "Audit Log", section: .system, tab: 4, keywords: "history events security logins"),
        .init(title: "System Settings", section: .system, tab: 9, keywords: "general advanced web interface gui port https timezone language keyboard console motd banner"),
        .init(title: "Email", section: .system, tab: 9, keywords: "mail smtp notifications test"),
        .init(title: "Alert Services", section: .system, tab: 9, keywords: "notifications slack telegram pagerduty webhook"),
        .init(title: "TrueNAS Connect", section: .system, tab: 9, keywords: "cloud account link remote"),
        .init(title: "TrueCommand", section: .system, tab: 9, keywords: "cloud api key"),
        .init(title: "License", section: .system, tab: 9, keywords: "enterprise serial contract"),
        .init(title: "Support", section: .system, tab: 9, keywords: "help ticket bug forum proactive"),
        .init(title: "Signing Requests", section: .credentials, tab: 3, keywords: "csr certificate acme lets encrypt"),
        .init(title: "DNS Providers", section: .credentials, tab: 3, keywords: "acme lets encrypt cloudflare route53 authenticator"),
        .init(title: "All Graphs", section: .reporting, keywords: "disk temperature ups processes uptime"),
        .init(title: "Reporting Exporters", section: .reporting, keywords: "graphite metrics"),
        .init(title: "Alert Rules", section: .system, tab: 9, keywords: "notifications classes policy level frequency"),
        .init(title: "Time Servers", section: .system, tab: 9, keywords: "ntp clock chrony"),
        .init(title: "Configuration File", section: .system, tab: 9, keywords: "backup restore config save upload reset factory defaults"),
        .init(title: "Cron Jobs", section: .system, tab: 9, keywords: "schedule command task"),
        .init(title: "Startup and Shutdown Scripts", section: .system, tab: 9, keywords: "init postinit preinit"),
        .init(title: "Tunables", section: .system, tab: 9, keywords: "sysctl zfs udev kernel parameters"),
        .init(title: "System Log", section: .system, tab: 9, keywords: "syslog remote logging"),
        .init(title: "Isolated GPUs", section: .system, tab: 9, keywords: "gpu passthrough nvidia sed kmip system dataset kernel"),
        .init(title: "Restart and Shut Down", section: .system, tab: 9, keywords: "reboot power off debug"),
        .init(title: "Boot Disks", section: .system, tab: 1, keywords: "boot pool mirror attach replace scrub"),
        .init(title: "Update", section: .system, tab: 5, keywords: "upgrade version release train"),
        .init(title: "Servers", section: .settings, keywords: "add host address api key password sign in connection"),
        .init(title: "Auto-Refresh", section: .settings, keywords: "polling interval"),
        .init(title: "Notifications", section: .settings, keywords: "alerts push widget background"),
        .init(title: "Appearance", section: .settings, keywords: "accent color colour theme compact mode"),
        .init(title: "Dashboard Cards", section: .settings, keywords: "reorder hide customise customize"),
        .init(title: "Haptic Feedback", section: .settings, keywords: "vibration"),
    ]

    /// Entries containing every word of `query`, with matches in the title first.
    static func matching(_ query: String) -> [SearchEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let found = all.filter { entry in
            if let since = entry.since, !AccountAccess.shared.isAtLeast(since) { return false }
            let text = "\(entry.title) \(entry.section.title) \(entry.keywords)"
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
        let inTitle = found.filter { entry in words.allSatisfy { entry.title.localizedStandardContains($0) } }
        return inTitle + found.filter { !inTitle.contains($0) }
    }
}

private struct OpensRequestedTab: ViewModifier {
    let title: String
    let shown: [Int]
    @Binding var segment: Int
    private let navigator = Navigator.shared

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onChange(of: navigator.requestedTab) { apply() }
    }

    private func apply() {
        guard let request = navigator.requestedTab, request.section.title == title else { return }
        if let tab = request.tab, shown.contains(tab) { segment = tab }
        navigator.requestedTab = nil
    }
}

extension View {
    /// Lets search open one tab of a screen. `title` is the section's title.
    func opensRequestedTab(title: String, shown: [Int], segment: Binding<Int>) -> some View {
        modifier(OpensRequestedTab(title: title, shown: shown, segment: segment))
    }
}
