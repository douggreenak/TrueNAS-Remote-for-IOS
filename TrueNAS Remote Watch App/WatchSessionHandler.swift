import Foundation
import WatchConnectivity

// Receives WatchConnectivity payloads from the paired iPhone and feeds them
// into WatchViewModel on the main actor.
//
// @MainActor matches the app-wide SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor
// build setting so activate(for:) and all property access are isolated to main.
// @preconcurrency on the WCSessionDelegate extension suppresses Swift 6
// actor-isolation diagnostics — WCSession calls delegate methods on its own
// background queue, which predates strict concurrency.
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

extension WatchSessionHandler: @preconcurrency WCSessionDelegate {
    func session(_ session: WCSession,
                 activationDidCompleteWith state: WCSessionActivationState,
                 error: (any Error)?) {}

    // Receive dictionary pushed by iOS via updateApplicationContext
    func session(_ session: WCSession,
                 didReceiveApplicationContext context: [String: Any]) {
        decode(context)
    }

    // Receive dictionary pushed by iOS via transferUserInfo (fallback path)
    func session(_ session: WCSession,
                 didReceiveUserInfo userInfo: [String: Any]) {
        decode(userInfo)
    }

    private func decode(_ dict: [String: Any]) {
        guard let data    = dict["payload"] as? Data,
              let payload = try? JSONDecoder().decode(WatchPayload.self, from: data)
        else { return }
        viewModel?.payload     = payload
        viewModel?.lastUpdated = Date()
    }
}
