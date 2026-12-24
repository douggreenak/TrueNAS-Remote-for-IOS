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
        /// Signs in with `username` and `password` instead of the API key.
        var usesPassword: Bool
        var username: String
        var password: String

        init(id: UUID = UUID(), name: String = "", hostURL: String = "", apiKey: String = "",
             usesPassword: Bool = false, username: String = "", password: String = "") {
            self.id = id; self.name = name; self.hostURL = hostURL; self.apiKey = apiKey
            self.usesPassword = usesPassword; self.username = username; self.password = password
        }

        /// Profiles saved by earlier versions have only an API key.
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id           = try c.decode(UUID.self, forKey: .id)
            name         = try c.decode(String.self, forKey: .name)
            hostURL      = try c.decode(String.self, forKey: .hostURL)
            apiKey       = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
            usesPassword = try c.decodeIfPresent(Bool.self, forKey: .usesPassword) ?? false
            username     = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
            password     = ""    // only ever in the Keychain
        }

        var credentials: Credentials {
            usesPassword ? .password(username: username, password: password) : .apiKey(apiKey)
        }

        var canConnect: Bool { !hostURL.isEmpty && credentials.isComplete }

        var displayName: String { name.isEmpty ? (hostURL.isEmpty ? "Unnamed Server" : hostURL) : name }
    }

    var servers: [ServerProfile] = []
    var activeServerID: UUID? = nil
    var activeServer: ServerProfile? { servers.first { $0.id == activeServerID } }

    /// Toggled every time the active server changes; views observe this to reload.
    var serverSwitchToken = false

    // ── Connection ──────────────────────────────────────────────────────────
    /// The active server as last applied; `ServerProfile` holds every other one.
    private(set) var connection = ServerProfile()
    var hostURL: String { connection.hostURL }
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

        func value(_ celsius: Double) -> Double { self == .celsius ? celsius : celsius * 9 / 5 + 32 }
        func format(_ celsius: Double) -> String { String(format: "%.0f\(symbol)", value(celsius)) }
        func format(_ celsius: Int) -> String { format(Double(celsius)) }
    }

    var temperatureUnit: TemperatureUnit = .celsius

    // ── Dashboard card visibility ────────────────────────────────────────────
    var dashboardCards = DashboardCard.allCases {
        didSet { defaults.set(dashboardCards.map(\.rawValue), forKey: "dashboardCards") }
    }
    var hiddenCards: Set<DashboardCard> = [] {
        didSet { defaults.set(hiddenCards.map(\.rawValue), forKey: "hiddenDashboardCards") }
    }

    // ── Customisation (#20) ─────────────────────────────────────────────────
    var hapticsEnabled = true
    var compactMode    = false
    /// Tells about new alerts while the app is closed.
    var alertNotifications = false {
        didSet { defaults.set(alertNotifications, forKey: "alertNotifications") }
    }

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
        dashboardCards = DashboardCard.order(saved: defaults.stringArray(forKey: "dashboardCards") ?? [])
        if let hidden = defaults.stringArray(forKey: "hiddenDashboardCards") {
            hiddenCards = Set(hidden.compactMap(DashboardCard.init))
        } else {
            // Earlier versions kept one switch per card.
            let switches: [(String, DashboardCard)] = [("showPoolHealthCard", .pools), ("showTemperatureCard", .temperature),
                                                       ("showNetworkCard", .network), ("showAlertBanner", .alerts)]
            hiddenCards = Set(switches.filter { defaults.object(forKey: $0.0) as? Bool == false }.map(\.1))
        }

        // Customisation
        hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        compactMode    = defaults.object(forKey: "compactMode")    as? Bool ?? false

        alertNotifications = defaults.bool(forKey: "alertNotifications")

        // Load server profiles
        if let data    = defaults.data(forKey: "serverProfiles"),
           let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            servers = decoded
        }
        let hasPlaintextKeys = servers.contains { !$0.apiKey.isEmpty }
        for i in servers.indices where servers[i].apiKey.isEmpty {
            servers[i].apiKey = KeychainManager.load(key: Self.keychainKey(for: servers[i].id)) ?? ""
        }
        for i in servers.indices {
            servers[i].password = KeychainManager.load(key: Self.passwordKey(for: servers[i].id)) ?? ""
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

        if hasPlaintextKeys { _saveServerProfiles() }

        // Ensure activeServerID refers to an existing profile; fall back to first
        if servers.first(where: { $0.id == activeServerID }) == nil {
            activeServerID = servers.first?.id
        }

        // Apply active credentials — use empty-string-aware fallback so a profile
        // that was saved with blank values still recovers from the legacy Keychain.
        connection = activeServer ?? ServerProfile()
        if connection.hostURL.isEmpty { connection.hostURL = legacyHost }
        if connection.apiKey.isEmpty && !connection.usesPassword { connection.apiKey = legacyAPIKey }

        network.configure(host: hostURL, credentials: connection.credentials)
        if connection.canConnect { network.preconnect() }
    }

    // MARK: - Save (settings persistence)
    /// Persists all settings to UserDefaults and (when `configure` is true) applies
    /// active server credentials to the network manager.
    /// Pass `configure: false` when saving non-credential settings (appearance, polling,
    /// dashboard toggles) to avoid dropping and re-establishing the active connection.
    func save(configure: Bool = true) {
        _syncActiveServerToList()

        // Only overwrite Keychain when we actually have credentials.
        // Guarding against empty strings prevents a deleteServer() → save() sequence
        // from wiping valid legacy Keychain entries with blanks, which would break
        // the migration path on the next cold launch.
        if !hostURL.isEmpty { KeychainManager.save(hostURL, for: KeychainManager.hostURLKey) }
        if !connection.apiKey.isEmpty { KeychainManager.save(connection.apiKey, for: KeychainManager.apiKeyKey) }

        defaults.set(refreshInterval,            forKey: "refreshInterval")
        defaults.set(accentColorOption.rawValue,  forKey: "accentColorOption")
        defaults.set(temperatureUnit.rawValue,    forKey: "temperatureUnit")
        defaults.set(hapticsEnabled,              forKey: "hapticsEnabled")
        defaults.set(compactMode,                 forKey: "compactMode")

        _saveServerProfiles()

        if configure && connection.canConnect {
            network.configure(host: hostURL, credentials: connection.credentials)
        }
    }

    // MARK: - Server Management

    func addServer(_ profile: ServerProfile) {
        servers.append(profile)
        _saveServerProfiles()
    }

    func updateServer(_ profile: ServerProfile) {
        guard let idx = servers.firstIndex(where: { $0.id == profile.id }) else { return }
        servers[idx] = profile
        if profile.password.isEmpty { KeychainManager.delete(key: Self.passwordKey(for: profile.id)) }
        if profile.id == activeServerID {
            connection = profile
            network.configure(host: hostURL, credentials: connection.credentials)
        }
        _saveServerProfiles()
    }

    func deleteServer(id: UUID) {
        servers.removeAll { $0.id == id }
        KeychainManager.delete(key: Self.keychainKey(for: id))
        KeychainManager.delete(key: Self.passwordKey(for: id))
        if activeServerID == id {
            BackgroundCheck.forget()
            activeServerID = servers.first?.id
            connection = activeServer ?? ServerProfile()
            // Only reconfigure if a replacement server exists; otherwise leave the
            // network manager at its current configuration so that save() called
            // later (e.g. accent-colour tap) doesn't write "" to Keychain.
            if connection.canConnect {
                network.configure(host: hostURL, credentials: connection.credentials)
            }
        }
        _saveServerProfiles()
    }

    func switchToServer(_ profile: ServerProfile) {
        guard profile.id != activeServerID else { return }
        _syncActiveServerToList()
        BackgroundCheck.forget()
        activeServerID   = profile.id
        connection       = profile
        connectionStatus = .untested
        _saveServerProfiles()
        network.configure(host: hostURL, credentials: connection.credentials)
        if connection.canConnect { network.preconnect() }
        serverSwitchToken.toggle()          // signals views to reload
    }

    // MARK: - Connection test

    /// Tests the active server's connection using `configureAndTest` so credentials
    /// are applied atomically on the actor before the connection attempt.
    /// Used by SetupWizardView.
    func testConnection() async {
        connectionStatus = .testing
        do {
            try await network.configureAndTest(host: hostURL, credentials: connection.credentials)
            connectionStatus = .success
            save(configure: false)   // persist without dropping the just-proven connection
        } catch {
            connectionStatus = .failure(error.localizedDescription)
        }
    }

    /// Tests a connection to any server's credentials without permanently switching.
    /// If the tested credentials differ from the active server the active connection
    /// is restored afterward (best-effort via the fire-and-forget configure path).
    /// Returns the resulting `ConnectionStatus` so callers can display it locally.
    func testServerConnection(_ profile: ServerProfile) async -> ConnectionStatus {
        guard profile.canConnect else { return .failure("Fill in the server and sign-in details first.") }
        let active = connection
        let testingActive = profile.hostURL == active.hostURL && profile.credentials == active.credentials
        defer {
            if !testingActive && active.canConnect {
                network.configure(host: active.hostURL, credentials: active.credentials)
            }
        }
        do {
            try await network.configureAndTest(host: profile.hostURL, credentials: profile.credentials)
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Takes on what the setup wizard collected, as the active server.
    func setUp(_ profile: ServerProfile) {
        connection = profile
        if let idx = servers.firstIndex(where: { $0.id == activeServerID }) {
            connection.id = servers[idx].id
            connection.name = servers[idx].name
        } else {
            servers.append(profile)
            activeServerID = profile.id
        }
        save()
    }

    // MARK: - Private Helpers

    private func _syncActiveServerToList() {
        guard let id  = activeServerID,
              let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        var profile = connection
        profile.id = id
        profile.name = servers[idx].name
        servers[idx] = profile
    }

    private static func keychainKey(for id: UUID) -> String { "apiKey.\(id.uuidString)" }
    private static func passwordKey(for id: UUID) -> String { "password.\(id.uuidString)" }

    private func _saveServerProfiles() {
        // API keys belong in the Keychain. A key is left out of preferences only
        // once it can be read back, so a failed write never loses it.
        let stored = servers.map { profile -> ServerProfile in
            var copy = profile
            let account = Self.keychainKey(for: profile.id)
            if !profile.apiKey.isEmpty {
                KeychainManager.save(profile.apiKey, for: account)
                if KeychainManager.load(key: account) == profile.apiKey { copy.apiKey = "" }
            }
            // Unlike a key, a password can be typed again, so it is never left in preferences.
            // An empty one may only mean the Keychain could not be read, so it deletes nothing.
            if !profile.password.isEmpty {
                KeychainManager.save(profile.password, for: Self.passwordKey(for: profile.id))
            }
            copy.password = ""
            return copy
        }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: "serverProfiles")
        }
        defaults.set(activeServerID?.uuidString, forKey: "activeServerID")
    }
}
