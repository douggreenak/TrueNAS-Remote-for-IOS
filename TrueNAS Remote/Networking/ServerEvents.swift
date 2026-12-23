import Foundation
import Observation
import SwiftUI

/// Changes the server announces. Screens reload what changed; job progress is
/// applied as it arrives.
@Observable
final class ServerEvents {
    static let shared = ServerEvents()

    /// Subscribed to on every new connection.
    nonisolated static let collections = ["core.get_jobs", "alert.list", "app.query",
                                          "vm.query", "service.query", "pool.query", "container.query"]

    /// How many times each collection has changed.
    private(set) var revisions: [String: Int] = [:]
    @ObservationIgnored private var connections = 0

    func revision(of collections: [String]) -> Int {
        collections.reduce(0) { $0 + (revisions[$1] ?? 0) }
    }

    /// `params` is the body of a `collection_update` notification.
    func receive(_ params: Data) {
        nonisolated struct Update: Decodable { let collection: String }
        guard let update = try? JSONDecoder().decode(Update.self, from: params) else { return }
        revisions[update.collection, default: 0] += 1
        if update.collection == "core.get_jobs" { JobCenter.shared.apply(event: params) }
    }

    /// Changes made while disconnected were not announced, so after a reconnect
    /// everything counts as changed.
    func connected() {
        connections += 1
        Task { await JobCenter.shared.refresh() }
        guard connections > 1 else { return }
        for collection in Self.collections { revisions[collection, default: 0] += 1 }
    }
}

private struct ReloadOnEvents: ViewModifier {
    let collections: [String]
    let action: () async -> Void
    @State private var seen: Int?

    func body(content: Content) -> some View {
        content.task {
            if seen == nil { seen = ServerEvents.shared.revision(of: collections) }
            // Checked once a second so that a burst of events causes one reload.
            while !Task.isCancelled {
                let now = ServerEvents.shared.revision(of: collections)
                if now != seen {
                    seen = now
                    await action()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

extension View {
    /// Runs `action` when the server reports a change. Changes that happen while the
    /// view is off screen are picked up when it returns.
    func reload(on collections: String..., action: @escaping () async -> Void) -> some View {
        modifier(ReloadOnEvents(collections: collections, action: action))
    }
}
