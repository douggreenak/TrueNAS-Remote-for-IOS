import Foundation
import Network
import Observation

/// Whether the server can currently be reached, for the offline banner.
@Observable
final class ConnectionMonitor {
    static let shared = ConnectionMonitor()

    /// `nil` while connected, or before anything has been tried.
    private(set) var offlineReason: String?
    private(set) var isRetrying = false
    /// A certificate waiting for the user to approve or refuse.
    var untrusted: CertificateTrust.Rejection?
    /// Screens able to show the question, front-most last.
    var presenters: [UUID] = []

    @ObservationIgnored private let path = NWPathMonitor()
    @ObservationIgnored private var lastPath: NWPath?

    func report(_ reason: String?) { offlineReason = reason }
    func askToTrust(_ rejection: CertificateTrust.Rejection) { untrusted = rejection }

    /// Rechecks the connection when the device moves between networks.
    func start() {
        guard path.pathUpdateHandler == nil else { return }
        path.pathUpdateHandler = { [weak self] new in
            Task { @MainActor in
                guard let self else { return }
                let changed = self.lastPath != nil && self.lastPath != new
                self.lastPath = new
                if changed && new.status == .satisfied { await self.retry() }
            }
        }
        path.start(queue: .global(qos: .utility))
    }

    func retry() async {
        guard !isRetrying else { return }
        isRetrying = true
        defer { isRetrying = false }
        await TrueNASNetworkManager.shared.verifyConnection()
    }
}
