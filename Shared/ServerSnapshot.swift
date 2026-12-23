import Foundation

/// The server's health when the app last checked it. The app writes it and the widgets show it.
nonisolated struct ServerSnapshot: Codable, Equatable, Sendable {
    enum Level: String, Codable, Sendable { case healthy, warning, critical }

    struct Pool: Codable, Equatable, Sendable {
        let name: String
        let status: String
        let isHealthy: Bool
        let usedFraction: Double
    }

    let server: String
    let level: Level
    let title: String
    let pools: [Pool]
    /// Alerts not dismissed, the worst first.
    let alerts: [String]
    let alertCount: Int
    let date: Date

    /// After this long, the last known state says little about the present one.
    static let staleAfter: TimeInterval = 6 * 3600
    func isStale(at now: Date) -> Bool { now.timeIntervalSince(date) >= Self.staleAfter }

    // MARK: Storage shared with the widgets

    static let group = "group.douggreenak.TrueNAS-Remote"
    private static let key = "serverSnapshot"

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: group)) -> ServerSnapshot? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(ServerSnapshot.self, from: $0) }
    }

    func save(to defaults: UserDefaults? = UserDefaults(suiteName: group)) {
        if let data = try? JSONEncoder().encode(self) { defaults?.set(data, forKey: Self.key) }
    }

    static func clear(in defaults: UserDefaults? = UserDefaults(suiteName: group)) { defaults?.removeObject(forKey: key) }
}
