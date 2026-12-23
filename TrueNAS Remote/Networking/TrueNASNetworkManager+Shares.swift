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
        struct Raw: Decodable {
            let id: Int; let path: String; let enabled: Bool?; let comment: String?
            let networks: [String]?; let hosts: [String]?
            let mapallUser: String?; let mapallGroup: String?
            let ro: Bool?; let alldirs: Bool?
        }
        return try await call(method: "sharing.nfs.query", as: [Raw].self).map {
            NFSShare(id: $0.id, path: $0.path, enabled: $0.enabled ?? true,
                     comment: $0.comment ?? "", networks: $0.networks ?? [],
                     hosts: $0.hosts ?? [], mapallUser: $0.mapallUser ?? "",
                     mapallGroup: $0.mapallGroup ?? "", readOnly: $0.ro ?? false,
                     alldirs: $0.alldirs ?? false)
        }
    }

    // MARK: - iSCSI
    func fetchISCSITargets() async throws -> [ISCSITarget] {
        struct Raw: Decodable {
            let id: Int; let name: String; let alias: String?; let mode: String?
        }
        return try await call(method: "iscsi.target.query", as: [Raw].self).map {
            ISCSITarget(id: $0.id, name: $0.name,
                        iqn: "iqn.2005-10.org.freenas.ctl:\($0.name)",
                        alias: $0.alias ?? "",
                        mode: $0.mode ?? "ISCSI", groups: [])
        }
    }

    func fetchISCSIExtents() async throws -> [ISCSIExtent] {
        // filesize is documented as string or integer.
        struct Size: Decodable {
            let bytes: Int64
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                bytes = try (try? c.decode(Int64.self)) ?? Int64(c.decode(String.self)) ?? 0
            }
        }
        struct Raw: Decodable {
            let id: Int; let name: String; let type: String?
            let path: String?; let filesize: Size?; let enabled: Bool?
        }
        return try await call(method: "iscsi.extent.query", as: [Raw].self).map {
            ISCSIExtent(id: $0.id, name: $0.name, type: $0.type ?? "DISK",
                        path: $0.path ?? "", size: $0.filesize?.bytes ?? 0,
                        enabled: $0.enabled ?? true)
        }
    }
}
