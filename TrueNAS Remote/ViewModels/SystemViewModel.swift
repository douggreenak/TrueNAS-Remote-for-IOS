import Foundation
import Observation

@Observable
class SystemViewModel {
    var alerts          : [TrueNASAlert]     = []
    var bootEnvironments: [BootEnvironment]  = []
    var users           : [TrueNASUser]      = []
    var groups          : [TrueNASGroup]     = []
    var certificates    : [Certificate]      = []
    var auditLog        : [AuditEntry]       = []
    var isLoading        = false
    var errorMessage     : String?
    var failures = LoadFailures()
    /// ID of the boot environment currently being activated — row shows spinner during wait.
    var activatingEnvID  : String?

    var activeAlerts: [TrueNASAlert] { alerts.filter { !$0.dismissed }.sorted { $0.level.sortPriority < $1.level.sortPriority } }
    var criticalCount: Int { activeAlerts.filter { $0.level == .critical || $0.level == .error }.count }

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful full refresh — skips re-fetch if < 120 s old.
    @ObservationIgnored private var lastLoaded: Date?

    /// Full refresh: alerts, users, groups, certs, boot envs, audit log.
    /// Skips the network fetch if data is already fresh (< 120 s) unless `force` is `true`.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 120 { return }
        guard !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }

        async let a = attempt { try await network.fetchAlerts() }
        async let u = attempt { try await network.fetchUsers() }
        async let g = attempt { try await network.fetchGroups() }
        async let c = attempt { try await network.fetchCertificates() }
        async let b = attempt { try await network.fetchBootEnvironments() }
        async let l = attempt { try await network.fetchAuditLog() }
        if let value = failures.value("alerts", await a) { alerts = value }
        if let value = failures.value("users", await u) { users = value }
        if let value = failures.value("groups", await g) { groups = value }
        if let value = failures.value("certificates", await c) { certificates = value }
        if let value = failures.value("boot environments", await b) { bootEnvironments = value }
        if let value = failures.value("the audit log", await l) { auditLog = value }
        if failures.isComplete { lastLoaded = Date() }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    /// Alerts alone: they are shown on every screen and change more often than the rest.
    func refreshAlerts() async {
        let result = await attempt { try await network.fetchAlerts() }
        if let value = failures.value("alerts", result) { alerts = value }
    }

    func setDismissed(_ dismissed: Bool, _ alert: TrueNASAlert) async throws {
        if dismissed { try await network.dismissAlert(uuid: alert.id) }
        else { try await network.restoreAlert(uuid: alert.id) }
        if let i = alerts.firstIndex(where: { $0.id == alert.id }) { alerts[i].dismissed = dismissed }
        Notices.shared.show(dismissed ? "Alert dismissed" : "Alert restored")
    }

    func activateBootEnv(_ env: BootEnvironment) async {
        activatingEnvID = env.id
        defer { activatingEnvID = nil }
        do {
            try await network.activateBootEnvironment(id: env.id)
            Notices.shared.show("\(env.name) will be used at the next boot")
            for i in bootEnvironments.indices {
                let e = bootEnvironments[i]
                bootEnvironments[i] = BootEnvironment(id: e.id, name: e.name, created: e.created,
                                                       size: e.size, active: e.id == env.id,
                                                       keepForever: e.keepForever)
            }
        } catch { errorMessage = error.localizedDescription }
    }

}
