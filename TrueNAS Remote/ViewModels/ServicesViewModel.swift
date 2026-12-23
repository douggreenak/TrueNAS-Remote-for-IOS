import Foundation
import Observation

@Observable
class ServicesViewModel {
    var services    : [SystemService]  = []
    var vms         : [VirtualMachine] = []
    var apps        : [InstalledApp]   = []
    var containers  : [Container]      = []
    var isLoading   = false
    var errorMessage: String?
    var failures = LoadFailures()
    var actionError : String?

    /// IDs of entities that have an in-flight control action (start/stop/restart).
    /// Views use these to show per-row spinners and disable action buttons.
    var actingServiceIDs : Set<Int>    = []
    var actingVMIDs      : Set<Int>    = []
    var actingAppIDs     : Set<String> = []

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful refresh — skips re-fetch if < 20 s old.
    @ObservationIgnored private var lastLoaded: Date?

    /// Full refresh: services, VMs, apps.
    /// Skips the network fetch if data is fresh (< 20 s) unless `force` is `true`.
    /// Short TTL since service/app states can change at any time.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 20 { return }
        guard !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        async let s = attempt { try await network.fetchServices() }
        async let v = attempt { try await network.fetchVMs() }
        async let a = attempt { try await network.fetchApps() }
        async let c = attempt { try await network.fetchContainers() }
        if let value = failures.value("services", await s) { services = value }
        if let value = failures.value("virtual machines", await v) { vms = value }
        if let value = failures.value("apps", await a) { apps = value }
        if let value = failures.value("containers", await c) { containers = value }
        if failures.isComplete { lastLoaded = Date() }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    // MARK: - Service Control
    func controlService(_ service: SystemService, action: String) async {
        actionError = nil
        actingServiceIDs.insert(service.id)
        defer { actingServiceIDs.remove(service.id) }
        do {
            let job = try await network.controlService(name: service.name, action: action)
            try await JobCenter.shared.follow(job, title: "\(action.capitalized) \(service.displayName)")
            Notices.shared.show("\(action.capitalized) \(service.displayName): done")
            let newState: ServiceState = action == "stop" ? .stopped : .running
            if let i = services.firstIndex(where: { $0.id == service.id }) {
                services[i] = SystemService(id: service.id, name: service.name,
                                            displayName: service.displayName,
                                            state: newState, startOnBoot: service.startOnBoot)
            }
        } catch { actionError = error.localizedDescription }
    }

    func controlVM(_ vm: VirtualMachine, action: String) async {
        actionError = nil
        actingVMIDs.insert(vm.id)
        defer { actingVMIDs.remove(vm.id) }
        do {
            if let job = try await network.controlVM(id: vm.id, action: action) {
                try await JobCenter.shared.follow(job, title: "\(action.capitalized) \(vm.name)")
            }
            Notices.shared.show("\(action.capitalized) \(vm.name): done")
            let newState: VMState = action == "stop" ? .stopped : .running
            if let i = vms.firstIndex(where: { $0.id == vm.id }) {
                vms[i] = VirtualMachine(id: vm.id, name: vm.name, status: newState,
                                        cpuCount: vm.cpuCount, memoryMB: vm.memoryMB,
                                        description: vm.description,
                                        bootloader: vm.bootloader, autostart: vm.autostart,
                                        uptime: nil, pid: nil)
            }
        } catch { actionError = error.localizedDescription }
    }

    func controlApp(_ app: InstalledApp, action: String) async {
        actionError = nil
        actingAppIDs.insert(app.id)
        defer { actingAppIDs.remove(app.id) }
        do {
            let job = try await network.controlApp(id: app.id, action: action)
            try await JobCenter.shared.follow(job, title: "\(action.capitalized) \(app.name)")
            Notices.shared.show("\(action.capitalized) \(app.name): done")
            let newStatus: AppStatus = action == "stop" ? .stopped : .running
            if let i = apps.firstIndex(where: { $0.id == app.id }) {
                apps[i] = InstalledApp(id: app.id, name: app.name, version: app.version,
                                       status: newStatus, updateAvailable: app.updateAvailable,
                                       latestVersion: app.latestVersion, description: app.description,
                                       catalog: app.catalog, iconURL: app.iconURL,
                                       metadata: nil, portals: app.portals)
            }
        } catch { actionError = error.localizedDescription }
    }

}
