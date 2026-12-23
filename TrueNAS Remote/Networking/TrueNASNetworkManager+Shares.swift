import Foundation

extension TrueNASNetworkManager {

    // MARK: - SMB
    func fetchSMBShares() async throws -> [SMBShare] {
        try await call(method: "sharing.smb.query", as: [Draft].self).map { SMBShare(settings: $0) }
    }

    func fetchSMBAccess(share: String) async throws -> [SMBAccess] {
        let params = try JSONSerialization.data(withJSONObject: [["share_name": share]])
        let json = try await call(method: "sharing.smb.getacl", params: params, as: Draft.self)
        return (json["share_acl"].array ?? []).map { SMBAccess(Draft($0.object ?? [:])) }
    }

    /// Replaces the whole list. Every entry must have a level.
    func setSMBAccess(share: String, _ entries: [SMBAccess]) async throws {
        let list = entries.compactMap(\.parameters)
        guard list.count == entries.count else { throw NetworkError.decodingError("Choose a level for every entry first.") }
        try await send("sharing.smb.setacl", [["share_name": share, "share_acl": list] as [String: Any]])
    }

    /// Local accounts that may use SMB.
    func fetchSMBAccounts() async throws -> [SMBAccount] {
        struct User: Decodable { let username: String; let uid: Int }
        struct Group: Decodable { let group: String; let gid: Int }
        let params = try JSONSerialization.data(withJSONObject: [[["smb", "=", true], ["local", "=", true]]] as [Any])
        async let users = call(method: "user.query", params: params, as: [User].self)
        async let groups = call(method: "group.query", params: params, as: [Group].self)
        return try await users.map { SMBAccount(name: $0.username, number: $0.uid, isGroup: false) }
            + groups.map { SMBAccount(name: $0.group, number: $0.gid, isGroup: true) }
    }

    func fetchSMBSessions() async throws -> [SMBSession] {
        let params = try JSONSerialization.data(withJSONObject: ["ALL"])
        return try await call(method: "smb.status", params: params, as: [Draft].self).map { SMBSession($0) }
    }

    func toggleSMBShare(id: Int, enabled: Bool) async throws {
        // params: [id, update_dict]
        let params = try JSONSerialization.data(withJSONObject: [id, ["enabled": enabled]] as [Any])
        try await call(method: "sharing.smb.update", params: params)
    }

    // MARK: - NFS
    func fetchNFSShares() async throws -> [NFSShare] {
        try await call(method: "sharing.nfs.query", as: [Draft].self).map { NFSShare(settings: $0) }
    }

    // MARK: - iSCSI
    func fetchISCSITargets() async throws -> [ISCSITarget] {
        try await call(method: "iscsi.target.query", as: [Draft].self).map { ISCSITarget(settings: $0) }
    }

    func fetchISCSIExtents() async throws -> [ISCSIExtent] {
        try await call(method: "iscsi.extent.query", as: [Draft].self).map { ISCSIExtent(settings: $0) }
    }
}
