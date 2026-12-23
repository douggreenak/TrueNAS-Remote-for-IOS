import Foundation
import Observation

@Observable
class SharesViewModel {
    var smbShares    : [SMBShare]     = []
    var nfsShares    : [NFSShare]     = []
    var iscsiTargets : [ISCSITarget]  = []
    var iscsiExtents : [ISCSIExtent]  = []
    var iscsiPortals : [Draft] = []
    var iscsiInitiators: [Draft] = []
    var iscsiAuths   : [Draft] = []
    /// Which target offers which extent.
    var iscsiLinks   : [Draft] = []
    var nvmeSubsystems: [Draft] = []
    var nvmeNamespaces: [Draft] = []
    var nvmePorts    : [Draft] = []
    var nvmeHosts    : [Draft] = []
    /// Which subsystem is reachable at which port, and by which host.
    var nvmePortLinks: [Draft] = []
    var nvmeHostLinks: [Draft] = []
    var iscsiBaseName = "iqn.2005-10.org.freenas.ctl"
    var isLoading    = false
    var errorMessage : String?
    var failures = LoadFailures()
    /// IDs of SMB shares whose enable/disable toggle is in-flight.
    var togglingShareIDs: Set<Int> = []

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful refresh — skips re-fetch if < 60 s old.
    @ObservationIgnored private var lastLoaded: Date?

    /// Full refresh: SMB shares, NFS exports, iSCSI targets and extents.
    /// Skips the network fetch if data is fresh (< 60 s) unless `force` is `true`.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 60 { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let s = attempt { try await network.fetchSMBShares() }
        async let n = attempt { try await network.fetchNFSShares() }
        async let t = attempt { try await network.fetchISCSITargets() }
        async let e = attempt { try await network.fetchISCSIExtents() }
        if let value = failures.value("SMB shares", await s) { smbShares = value }
        if let value = failures.value("NFS exports", await n) { nfsShares = value }
        if let value = failures.value("iSCSI targets", await t) { iscsiTargets = value }
        if let value = failures.value("iSCSI extents", await e) { iscsiExtents = value }
        async let p = attempt { try await network.call(method: "iscsi.portal.query", as: [Draft].self) }
        async let i = attempt { try await network.call(method: "iscsi.initiator.query", as: [Draft].self) }
        async let a = attempt { try await network.call(method: "iscsi.auth.query", as: [Draft].self) }
        async let l = attempt { try await network.call(method: "iscsi.targetextent.query", as: [Draft].self) }
        async let g = attempt { try await network.fetchDraft("iscsi.global.config") }
        if let value = failures.value("iSCSI portals", await p) { iscsiPortals = value }
        if let value = failures.value("iSCSI initiators", await i) { iscsiInitiators = value }
        if let value = failures.value("iSCSI accounts", await a) { iscsiAuths = value }
        if let value = failures.value("iSCSI disks", await l) { iscsiLinks = value }
        if let value = failures.value("iSCSI settings", await g), let name = value["basename"].string { iscsiBaseName = name }
        for (service, label, list) in [("subsys", "NVMe-oF subsystems", \SharesViewModel.nvmeSubsystems), ("namespace", "NVMe-oF namespaces", \.nvmeNamespaces),
                                       ("port", "NVMe-oF ports", \.nvmePorts), ("host", "NVMe-oF hosts", \.nvmeHosts),
                                       ("port_subsys", "NVMe-oF port links", \.nvmePortLinks), ("host_subsys", "NVMe-oF host links", \.nvmeHostLinks)] {
            if let value = failures.value(label, await attempt { try await network.call(method: "nvmet.\(service).query", as: [Draft].self) }) { self[keyPath: list] = value }
        }
        if failures.isComplete { lastLoaded = Date() }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    func toggleSMB(share: SMBShare) async {
        togglingShareIDs.insert(share.id)
        defer { togglingShareIDs.remove(share.id) }
        do {
            try await network.toggleSMBShare(id: share.id, enabled: !share.enabled)
            Notices.shared.show("\(share.name) \(share.enabled ? "disabled" : "enabled")")
            if let i = smbShares.firstIndex(where: { $0.id == share.id }) {
                smbShares[i].settings["enabled"] = .bool(!share.enabled)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    /// Creates something, or changes the one with `id`. `service` is such as "sharing.smb".
    /// Throws so that the form can show what was wrong and stay open.
    func save(_ service: String, id: Int?, _ changes: Draft) async throws {
        if let id { try await network.update("\(service).update", id: id, changes) }
        else { try await network.create("\(service).create", changes) }
        Notices.shared.show(id == nil ? "Created" : "Changes saved")
        await refresh(force: true)
    }

    func delete(_ method: String, id: Int, done: String) async {
        do {
            try await network.remove(method, id: id)
            Notices.shared.show(done)
        } catch { errorMessage = error.localizedDescription }
        await refresh(force: true)
    }
}
