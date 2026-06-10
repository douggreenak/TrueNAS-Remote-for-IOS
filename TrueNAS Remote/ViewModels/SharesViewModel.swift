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
        do {
            async let s = network.fetchSMBShares()
            async let n = network.fetchNFSShares()
            async let t = network.fetchISCSITargets()
            async let e = network.fetchISCSIExtents()
            smbShares    = try await s
            nfsShares    = try await n
            iscsiTargets = try await t
            iscsiExtents = try await e
            lastLoaded = Date()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    func toggleSMB(share: SMBShare) async {
        togglingShareIDs.insert(share.id)
        defer { togglingShareIDs.remove(share.id) }
        do {
            try await network.toggleSMBShare(id: share.id, enabled: !share.enabled)
            if let i = smbShares.firstIndex(where: { $0.id == share.id }) {
                smbShares[i] = SMBShare(id: share.id, name: share.name, path: share.path,
                                        enabled: !share.enabled, comment: share.comment,
                                        readOnly: share.readOnly, browsable: share.browsable,
                                        guestOk: share.guestOk)
            }
        } catch { errorMessage = error.localizedDescription }
    }

}
