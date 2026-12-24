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
    /// Counts connections, so that a view can renew what belongs to one.
    private(set) var connections = 0

    /// The newest live figures, while something is following them.
    private(set) var live: LiveStats?
    private(set) var liveAt = Date.distantPast

    /// Who gets each stream that is being followed, by its name without arguments.
    @ObservationIgnored private var streams: [String: (Data) -> Void] = [:]

    /// Passes on what a stream sends until cancelled. `arguments` is JSON. Runs for one connection:
    /// start it again when `connections` changes.
    func follow(_ stream: String, _ arguments: String, _ receive: @escaping (Data) -> Void) async {
        streams[stream] = receive
        defer { streams[stream] = nil }
        if DemoServer.isEnabled {
            while !Task.isCancelled {
                if let body = DemoServer.streamEvent(stream) { self.receive(body) }
                try? await Task.sleep(for: .seconds(3))
            }
            return
        }
        let network = TrueNASNetworkManager.shared
        guard let id = try? await network.subscribe(to: "\(stream):\(arguments)") else { return }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        Task { try? await network.unsubscribe(id) }
    }

    func revision(of collections: [String]) -> Int {
        collections.reduce(0) { $0 + (revisions[$1] ?? 0) }
    }

    /// `params` is the body of a `collection_update` notification.
    func receive(_ params: Data) {
        nonisolated struct Update: Decodable { let collection: String }
        guard let update = try? JSONDecoder().decode(Update.self, from: params) else { return }
        // Its name includes its arguments.
        if update.collection.hasPrefix("reporting.realtime") {
            nonisolated struct Event: Decodable { let fields: LiveStats }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            if let event = try? decoder.decode(Event.self, from: params) {
                live = event.fields
                liveAt = Date()
            }
            return
        }
        if let stream = streams[String(update.collection.prefix { $0 != ":" })] { stream(params); return }
        revisions[update.collection, default: 0] += 1
        if update.collection == "core.get_jobs" { JobCenter.shared.apply(event: params) }
    }

    /// Receives live figures until cancelled. Runs for one connection: start it again
    /// when `connections` changes.
    func followLive() async {
        if DemoServer.isEnabled {
            while !Task.isCancelled {
                receive(DemoServer.liveEvent())
                try? await Task.sleep(for: .seconds(3))
            }
            return
        }
        let network = TrueNASNetworkManager.shared
        // Not permitted, or not connected: the charts still supply figures.
        guard let id = try? await network.subscribe(to: #"reporting.realtime:{"interval":3}"#) else { return }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        // This task is cancelled by now, and a call made from it would be too.
        Task { try? await network.unsubscribe(id) }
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
