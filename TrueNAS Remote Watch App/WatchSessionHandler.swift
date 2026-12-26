import Foundation
import WatchConnectivity

// Receives WatchConnectivity payloads from the paired iPhone and feeds them
// into WatchViewModel on the main actor.
//
// @MainActor matches the app-wide SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor
// build setting so activate(for:) and all property access are isolated to main.
// WCSession calls its delegate on its own queue: those methods are nonisolated
// and hand the received bytes to the main actor.
@MainActor
final class WatchSessionHandler: NSObject {
    private var viewModel: WatchViewModel?

    func activate(for vm: WatchViewModel) {
        viewModel = vm
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
}

extension WatchSessionHandler: WCSessionDelegate {
    /// Starts with what the iPhone sent last, which is not delivered again after a relaunch.
    nonisolated func session(_ session: WCSession,
                 activationDidCompleteWith state: WCSessionActivationState,
                 error: (any Error)?) {
        receive(session.receivedApplicationContext)
    }

    // Receive dictionary pushed by iOS via updateApplicationContext
    nonisolated func session(_ session: WCSession,
                 didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }

    // Receive dictionary pushed by iOS via transferUserInfo (fallback path)
    nonisolated func session(_ session: WCSession,
                 didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }

    nonisolated private func receive(_ dict: [String: Any]) {
        guard let data = dict["payload"] as? Data else { return }
        Task { @MainActor in self.apply(data) }
    }

    private func apply(_ data: Data) {
        guard let payload = try? JSONDecoder().decode(WatchPayload.self, from: data) else { return }
        viewModel?.payload     = payload
        viewModel?.lastUpdated = payload.timestamp
    }
}
