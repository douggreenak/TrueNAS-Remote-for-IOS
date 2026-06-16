import Foundation
#if canImport(WatchConnectivity)
import WatchConnectivity

// MARK: - iOS-side WatchConnectivity bridge

// WatchSyncManager pushes a WatchPayload snapshot to the paired Apple Watch
// every time DashboardView polls for fresh data.
//
// Usage (DashboardView): WatchSyncManager.shared.send(payload:)
//
// @MainActor matches SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor so send()
// can be called directly from @MainActor SwiftUI view code with no await.
// @preconcurrency suppresses Swift 6 actor-isolation diagnostics on the
// WCSessionDelegate callbacks which WCSession dispatches on its own queue.
@MainActor
final class WatchSyncManager: NSObject {
    static let shared = WatchSyncManager()

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(payload: WatchPayload) {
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

extension WatchSyncManager: @preconcurrency WCSessionDelegate {
    func session(_ session: WCSession,
                 activationDidCompleteWith state: WCSessionActivationState,
                 error: (any Error)?) {}
    // sessionDidBecomeInactive and sessionDidDeactivate are iOS-only delegate
    // methods required on the phone side of the WatchConnectivity bridge.
    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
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
    var pools:      [WatchPool]
    var timestamp:  Date
}

struct WatchPool: Codable {
    var name:        String
    var statusOK:    Bool
    var usedPercent: Double     // 0–100
}
