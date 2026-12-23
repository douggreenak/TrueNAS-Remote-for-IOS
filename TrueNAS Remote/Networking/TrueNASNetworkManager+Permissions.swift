import Foundation

extension TrueNASNetworkManager {
    func fetchACL(path: String) async throws -> FileACL {
        struct Stat: Decodable { let mode: Int }
        async let stat = call(method: "filesystem.stat", params: JSONSerialization.data(withJSONObject: [path]), as: Stat.self)
        // Simplified, with account names.
        let data = try await call(method: "filesystem.getacl", params: JSONSerialization.data(withJSONObject: [path, true, true] as [Any]))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetworkError.decodingError("The permissions could not be read in full.") }
        func account(_ name: String, _ id: String) -> String { json[name] as? String ?? (json[id] as? Int).map(String.init) ?? "" }
        let entries = json["acl"] as? [[String: Any]] ?? []
        let read = entries.compactMap { ACLEntry($0) }
        // Saving a list with an entry missing would take away someone's access.
        guard read.count == entries.count else { throw NetworkError.decodingError("The permissions could not be read in full.") }
        return FileACL(kind: (json["acltype"] as? String).flatMap(FileACL.Kind.init) ?? .disabled,
                       user: account("user", "uid"), group: account("group", "gid"),
                       isTrivial: json["trivial"] as? Bool ?? false,
                       mode: UnixMode(try await stat.mode), entries: read)
    }

    /// Presets that suit the kind of access list this folder has.
    func fetchACLPresets(path: String) async throws -> [ACLPreset] {
        let params = try JSONSerialization.data(withJSONObject: [["path": path, "format-options": ["resolve_names": true]] as [String: Any]])
        let data = try await call(method: "filesystem.acltemplate.by_path", params: params)
        let all = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        return all.compactMap { json in
            guard let id = json["id"] as? Int, let name = json["name"] as? String, let raw = json["acl"] as? [[String: Any]] else { return nil }
            let entries = raw.compactMap { ACLEntry($0) }
            guard entries.count == raw.count else { return nil }
            return ACLPreset(id: id, name: name, comment: json["comment"] as? String ?? "", entries: entries)
        }
    }

    /// Replaces any access list with Unix permissions. A job. Pass an owner only to change it.
    func setMode(path: String, mode: UnixMode, user: String?, group: String?, scope: PermissionScope) async throws -> Int {
        var data: [String: Any] = ["path": path, "mode": mode.octal, "options": scope.parameters.merging(["stripacl": true]) { $1 }]
        if let user { data["user"] = user }
        if let group { data["group"] = group }
        return try await start("filesystem.setperm", [data])
    }

    /// A job. Pass an owner only to change it.
    func setACL(path: String, kind: FileACL.Kind, entries: [ACLEntry], user: String?, group: String?, scope: PermissionScope) async throws -> Int {
        var data: [String: Any] = ["path": path, "acltype": kind.rawValue, "dacl": entries.map { $0.parameters(for: kind) },
                                   "options": scope.parameters]
        if let user { data["user"] = user }
        if let group { data["group"] = group }
        return try await start("filesystem.setacl", [data])
    }
}
