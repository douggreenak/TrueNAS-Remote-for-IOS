import Foundation
import Observation

@Observable
class SharesViewModel {
    var smbShares    : [SMBShare]     = []
    var nfsShares    : [NFSShare]     = []
    var iscsiTargets : [ISCSITarget]  = []
    var iscsiExtents : [ISCSIExtent]  = []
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
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        async let s = attempt { try await network.fetchSMBShares() }
        async let n = attempt { try await network.fetchNFSShares() }
        async let t = attempt { try await network.fetchISCSITargets() }
        async let e = attempt { try await network.fetchISCSIExtents() }
        if let value = failures.value("SMB shares", await s) { smbShares = value }
        if let value = failures.value("NFS exports", await n) { nfsShares = value }
        if let value = failures.value("iSCSI targets", await t) { iscsiTargets = value }
        if let value = failures.value("iSCSI extents", await e) { iscsiExtents = value }
        if failures.items.isEmpty { lastLoaded = Date() }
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
                smbShares[i] = SMBShare(id: share.id, name: share.name, path: share.path,
                                        enabled: !share.enabled, comment: share.comment,
                                        readOnly: share.readOnly, browsable: share.browsable,
                                        guestOk: share.guestOk)
            }
        } catch { errorMessage = error.localizedDescription }
    }

}
