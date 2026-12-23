import Foundation

extension TrueNASNetworkManager {

    // MARK: - System Services
    func fetchServices() async throws -> [SystemService] {
        struct Raw: Decodable {
            let id: Int; let service: String; let state: String; let enable: Bool
        }
        return try await call(method: "service.query", as: [Raw].self).map {
            SystemService(id: $0.id,
                          name: $0.service,
                          displayName: SystemService.wellKnown[$0.service]
                              ?? $0.service.replacingOccurrences(of: "_", with: " ").capitalized,
                          state: ServiceState(rawValue: $0.state) ?? .unknown,
                          startOnBoot: $0.enable)
        }
    }

    func controlService(name: String, action: String) async throws -> Int {
        // service.start/stop/restart were removed in 27.0. `silent: false` makes a
        // failure raise an error instead of returning false.
        let params = try JSONSerialization.data(withJSONObject:
            [action.uppercased(), name, ["silent": false]] as [Any])
        return try await call(method: "service.control", params: params, as: Int.self)
    }

    // MARK: - Containers
    func fetchContainers() async throws -> [Container] {
        struct Raw: Decodable {
            let id: Int; let name: String; let description: String?
            let memory: Int64?                  // MiB
            let autostart: Bool?
            let status: StatusRaw
            struct StatusRaw: Decodable { let state: String }
        }
        /// 25.10 keeps containers with its other virtual instances.
        struct Legacy: Decodable {
            let id: String; let name: String; let type: String?; let status: String
            let memory: Int64?                  // bytes
            let autostart: Bool?
        }
        do {
            return try await call(method: "container.query", as: [Raw].self).map {
                Container(id: String($0.id), name: $0.name, description: $0.description ?? "",
                          status: VMState(rawValue: $0.status.state) ?? .unknown,
                          memoryBytes: $0.memory.map { $0 * 1_048_576 }, autostart: $0.autostart ?? false)
            }
        } catch NetworkError.rpcError(-32601, _) {
            return try await call(method: "virt.instance.query", as: [Legacy].self)
                .filter { $0.type != "VM" }
                .map {
                    Container(id: $0.id, name: $0.name, description: "",
                              status: VMState(rawValue: $0.status) ?? .unknown,
                              memoryBytes: $0.memory, autostart: $0.autostart ?? false)
                }
        }
    }

    // MARK: - Virtual Machines
    func fetchVMs() async throws -> [VirtualMachine] {
        struct Raw: Decodable {
            let id: Int; let name: String; let description: String?
            let vcpus: Int?; let cores: Int?; let threads: Int?
            let memory: Int?                    // memory is already in MB from the API
            let bootloader: String?
            let autostart: Bool?
            let status: StatusRaw
            struct StatusRaw: Decodable { let state: String; let pid: Int? }
        }
        return try await call(method: "vm.query", as: [Raw].self).map {
            VirtualMachine(id: $0.id, name: $0.name,
                           status: VMState(rawValue: $0.status.state) ?? .unknown,
                           cpuCount: ($0.vcpus ?? 1) * ($0.cores ?? 1) * ($0.threads ?? 1),
                           memoryMB: $0.memory ?? 512,   // already MB — do NOT divide
                           description: $0.description ?? "",
                           bootloader: $0.bootloader ?? "UEFI",
                           autostart: $0.autostart ?? false,
                           uptime: nil, pid: $0.status.pid)
        }
    }

    /// Returns a job ID for stop and restart; start and power off finish immediately.
    func controlVM(id: Int, action: String) async throws -> Int? {
        // params: [vm_id]
        let params = try JSONSerialization.data(withJSONObject: [id])
        let method = "vm.\(action)"
        if action == "stop" || action == "restart" {
            return try await call(method: method, params: params, as: Int.self)
        }
        try await call(method: method, params: params)
        return nil
    }

    // MARK: - Apps
    func fetchApps() async throws -> [InstalledApp] {
        struct Raw: Decodable {
            let id: String; let name: String; let state: String?
            let humanVersion: String?; let upgradeAvailable: Bool?
            let metadata: MetaRaw?
            let customApp: Bool?; let notes: String?; let activeWorkloads: Workloads?
            struct Workloads: Decodable { let containerDetails: [AppContainer]? }
            let portals: [String: String]?   // portal name → URL, e.g. {"Web UI": "http://…"}
            struct MetaRaw: Decodable {
                let description: String?
                let train: String?
                let icon: String?   // URL to app icon, e.g. https://media.sys.truenas.net/apps/…
            }
        }
        let raws = try await call(method: "app.query", as: [Raw].self)
        return raws.map { r in
            InstalledApp(id: r.id, name: r.name,
                         version: r.humanVersion ?? "—",
                         status: AppStatus(rawValue: r.state ?? "UNKNOWN") ?? .unknown,
                         updateAvailable: r.upgradeAvailable ?? false,
                         latestVersion: nil,
                         description: r.metadata?.description ?? "",
                         catalog: r.metadata?.train ?? "TRUENAS",
                         iconURL: r.metadata?.icon,
                         metadata: nil,
                         portals: r.portals ?? [:], isCustom: r.customApp ?? false, notes: r.notes,
                         containers: r.activeWorkloads?.containerDetails ?? [])
        }
    }

    func controlApp(id: String, action: String) async throws -> Int {
        // params: [app_id]
        let params = try JSONSerialization.data(withJSONObject: [id])
        // There is no app.restart; app.redeploy recreates the app's containers.
        let method = action == "restart" ? "app.redeploy" : "app.\(action)"
        return try await call(method: method, params: params, as: Int.self)
    }
}
