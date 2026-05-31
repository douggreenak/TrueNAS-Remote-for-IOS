import Foundation
import SwiftUI
import Observation

@Observable
class SettingsViewModel {

    // ── Server Profiles (#13) ────────────────────────────────────────────────
    struct ServerProfile: Identifiable, Codable, Equatable {
        var id: UUID
        var name: String
        var hostURL: String
        var apiKey: String

        init(id: UUID = UUID(), name: String = "", hostURL: String = "", apiKey: String = "") {
            self.id = id; self.name = name; self.hostURL = hostURL; self.apiKey = apiKey
        }

        var displayName: String { name.isEmpty ? (hostURL.isEmpty ? "Unnamed Server" : hostURL) : name }
    }

    var servers: [ServerProfile] = []
    var activeServerID: UUID? = nil
    var activeServer: ServerProfile? { servers.first { $0.id == activeServerID } }

    /// Toggled every time the active server changes; views observe this to reload.
    var serverSwitchToken = false

    // ── Connection ──────────────────────────────────────────────────────────
    var hostURL          = ""
    var apiKey           = ""
    var connectionStatus = ConnectionStatus.untested

    enum ConnectionStatus: Equatable {
        case untested, testing, success, failure(String)
        var label: String {
            switch self {
            case .untested:        return "Not tested"
            case .testing:         return "Testing…"
            case .success:         return "Connected"
            case .failure(let e):  return "Failed: \(e)"
            }
        }
    }

    // ── Polling ─────────────────────────────────────────────────────────────
    var refreshInterval = 30

    static let refreshOptions: [(label: String, seconds: Int)] = [
        ("5 s",   5),
        ("15 s",  15),
        ("30 s",  30),
        ("1 min", 60),
        ("2 min", 120),
        ("5 min", 300),
        ("Never", 0),
    ]

    // ── Appearance ──────────────────────────────────────────────────────────
    enum AccentColorOption: String, CaseIterable, Identifiable {
        case blue, indigo, purple, pink, red, orange, yellow, green, teal, mint
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var color: Color {
            switch self {
            case .blue:   return .blue
            case .indigo: return .indigo
            case .purple: return .purple
            case .pink:   return .pink
            case .red:    return .red
            case .orange: return .orange
            case .yellow: return .yellow
            case .green:  return .green
            case .teal:   return .teal
            case .mint:   return .mint
            }
        }
    }

    var accentColorOption: AccentColorOption = .blue
    var accentColor: Color { accentColorOption.color }

    // ── Units ───────────────────────────────────────────────────────────────
    enum TemperatureUnit: String, CaseIterable, Identifiable {
        case celsius, fahrenheit
        var id: String { rawValue }
        var label: String { self == .celsius ? "Celsius (°C)" : "Fahrenheit (°F)" }
        var symbol: String { self == .celsius ? "°C" : "°F" }

        func format(_ celsius: Double) -> String {
            let value = self == .celsius ? celsius : celsius * 9 / 5 + 32
            return String(format: "%.0f\(symbol)", value)
        }
    }

    var temperatureUnit: TemperatureUnit = .celsius

    // ── Dashboard card visibility ────────────────────────────────────────────
    var showPoolHealthCard    = true
    var showTemperatureCard   = true
    var showNetworkCard       = true
    var showAlertBanner       = true

    // ── Customisation (#20) ─────────────────────────────────────────────────
    var hapticsEnabled = true
    var compactMode    = false

    // ── Private ─────────────────────────────────────────────────────────────
    @ObservationIgnored private let network  = TrueNASNetworkManager.shared
    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: - Init
    init() {
        // Legacy single-server credentials (used for migration)
        let legacyHost   = KeychainManager.load(key: KeychainManager.hostURLKey) ?? ""
        let legacyAPIKey = KeychainManager.load(key: KeychainManager.apiKeyKey)  ?? ""

        // Polling
        refreshInterval = defaults.object(forKey: "refreshInterval") as? Int ?? 30

        // Appearance
        accentColorOption = AccentColorOption(
            rawValue: defaults.string(forKey: "accentColorOption") ?? "") ?? .blue

        // Units
        temperatureUnit = TemperatureUnit(
            rawValue: defaults.string(forKey: "temperatureUnit") ?? "") ?? .celsius

        // Dashboard cards
        showPoolHealthCard  = defaults.object(forKey: "showPoolHealthCard")  as? Bool ?? true
        showTemperatureCard = defaults.object(forKey: "showTemperatureCard") as? Bool ?? true
        showNetworkCard     = defaults.object(forKey: "showNetworkCard")     as? Bool ?? true
        showAlertBanner     = defaults.object(forKey: "showAlertBanner")     as? Bool ?? true

        // Customisation
        hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        compactMode    = defaults.object(forKey: "compactMode")    as? Bool ?? false

        // Load server profiles
        if let data    = defaults.data(forKey: "serverProfiles"),
           let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            servers = decoded
        }

        // Restore active server ID
        if let str  = defaults.string(forKey: "activeServerID"),
           let uuid = UUID(uuidString: str) {
            activeServerID = uuid
        }

        // Migration: no server profiles yet, but legacy credentials exist → create one
        if servers.isEmpty && !legacyHost.isEmpty {
            let migrated = ServerProfile(name: "TrueNAS", hostURL: legacyHost, apiKey: legacyAPIKey)
            servers        = [migrated]
            activeServerID = migrated.id
            _saveServerProfiles()
        }

        // Ensure activeServerID refers to an existing profile; fall back to first
        if servers.first(where: { $0.id == activeServerID }) == nil {
            activeServerID = servers.first?.id
        }

        // Apply active credentials
        hostURL = activeServer?.hostURL ?? legacyHost
        apiKey  = activeServer?.apiKey  ?? legacyAPIKey

        network.configure(host: hostURL, apiKey: apiKey)
        if !hostURL.isEmpty && !apiKey.isEmpty {
            network.preconnect()
        }
    }

    // MARK: - Save (current connection tab credentials + settings)
    func save() {
        _syncActiveServerToList()

        KeychainManager.save(hostURL, for: KeychainManager.hostURLKey)
        KeychainManager.save(apiKey,  for: KeychainManager.apiKeyKey)

        defaults.set(refreshInterval,            forKey: "refreshInterval")
        defaults.set(accentColorOption.rawValue,  forKey: "accentColorOption")
        defaults.set(temperatureUnit.rawValue,    forKey: "temperatureUnit")
        defaults.set(showPoolHealthCard,          forKey: "showPoolHealthCard")
        defaults.set(showTemperatureCard,         forKey: "showTemperatureCard")
        defaults.set(showNetworkCard,             forKey: "showNetworkCard")
        defaults.set(showAlertBanner,             forKey: "showAlertBanner")
        defaults.set(hapticsEnabled,              forKey: "hapticsEnabled")
        defaults.set(compactMode,                 forKey: "compactMode")

        _saveServerProfiles()
        network.configure(host: hostURL, apiKey: apiKey)
    }

    // MARK: - Server Management

    func addServer(_ profile: ServerProfile) {
        servers.append(profile)
        _saveServerProfiles()
    }

    func updateServer(_ profile: ServerProfile) {
        guard let idx = servers.firstIndex(where: { $0.id == profile.id }) else { return }
        servers[idx] = profile
        if profile.id == activeServerID {
            hostURL = profile.hostURL
            apiKey  = profile.apiKey
            network.configure(host: hostURL, apiKey: apiKey)
        }
        _saveServerProfiles()
    }

    func deleteServer(id: UUID) {
        servers.removeAll { $0.id == id }
        if activeServerID == id {
            activeServerID = servers.first?.id
            hostURL = activeServer?.hostURL ?? ""
            apiKey  = activeServer?.apiKey  ?? ""
            network.configure(host: hostURL, apiKey: apiKey)
        }
        _saveServerProfiles()
    }

    func switchToServer(_ profile: ServerProfile) {
        guard profile.id != activeServerID else { return }
        _syncActiveServerToList()
        activeServerID   = profile.id
        hostURL          = profile.hostURL
        apiKey           = profile.apiKey
        connectionStatus = .untested
        _saveServerProfiles()
        network.configure(host: hostURL, apiKey: apiKey)
        if !hostURL.isEmpty && !apiKey.isEmpty { network.preconnect() }
        serverSwitchToken.toggle()          // signals views to reload
    }

    // MARK: - Connection test
    func testConnection() async {
        save()
        connectionStatus = .testing
        do {
            try await network.testConnection()
            connectionStatus = .success
        } catch {
            connectionStatus = .failure(error.localizedDescription)
        }
    }

    // MARK: - Private Helpers

    private func _syncActiveServerToList() {
        guard let id  = activeServerID,
              let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[idx].hostURL = hostURL
        servers[idx].apiKey  = apiKey
    }

    private func _saveServerProfiles() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: "serverProfiles")
        }
        defaults.set(activeServerID?.uuidString, forKey: "activeServerID")
    }
}
