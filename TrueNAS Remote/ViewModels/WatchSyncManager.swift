import Foundation
#if canImport(WatchConnectivity)
import WatchConnectivity

// MARK: - iOS-side WatchConnectivity bridge

// WatchSyncManager pushes a WatchPayload snapshot to the paired Apple Watch
// every time DashboardView polls for fresh data.
//
// Usage (DashboardView): WatchSyncManager.shared.send(payload:)
//
// send() is called from views on the main actor. WCSession calls its delegate on
// its own queue, so those methods are nonisolated.
@MainActor
final class WatchSyncManager: NSObject {
    static let shared = WatchSyncManager()

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private var last: WatchPayload?

    /// Sends the last state again in another temperature unit.
    func use(_ unit: SettingsViewModel.TemperatureUnit) {
        guard var payload = last else { return }
        payload.isFahrenheit = unit == .fahrenheit
        send(payload: payload)
    }

    func send(payload: WatchPayload) {
        last = payload
        guard WCSession.isSupported(),
              WCSession.default.activationState == .activated
        else { return }
        #if os(iOS)
        guard WCSession.default.isWatchAppInstalled else { return }
        #endif
        guard let data = try? JSONEncoder().encode(payload) else { return }
        // updateApplicationContext replaces the previous context atomically —
        // better than transferUserInfo which queues every call and can pile up
        // stale snapshots while the Watch is unreachable.
        try? WCSession.default.updateApplicationContext(["payload": data])
    }
}

extension WatchSyncManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                 activationDidCompleteWith state: WCSessionActivationState,
                 error: (any Error)?) {}
    // sessionDidBecomeInactive and sessionDidDeactivate are iOS-only delegate
    // methods required on the phone side of the WatchConnectivity bridge.
    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    #endif
}

#else

// macOS stub — WatchConnectivity is not available on macOS; all calls are no-ops.
@MainActor
final class WatchSyncManager {
    static let shared = WatchSyncManager()
    private init() {}
    func send(payload: WatchPayload) {}
    func use(_ unit: SettingsViewModel.TemperatureUnit) {}
}

#endif

// MARK: - Shared data model (iOS + macOS side)
// Identical Codable layout to WatchPayload / WatchPool in the Watch target.
// Both sides are compiled separately — keep both definitions in sync.

struct WatchPayload: Codable {
    var hostname:   String
    var cpuPercent: Double      // 0–100
    var memPercent: Double      // 0–100
    var poolsOK:    Bool
    var alertCount: Int
    var tempC:      Double?     // CPU temperature °C; nil if reporting data not yet loaded
    var isFahrenheit: Bool?     // the unit to show it in; nil from older versions of the app
    var pools:      [WatchPool]
    var timestamp:  Date
}

struct WatchPool: Codable {
    var name:        String
    var statusOK:    Bool
    var usedPercent: Double     // 0–100
}
