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
    /// A sign-in waiting for a two-factor code.
    struct CodeRequest: Equatable { let username: String; let rejected: Bool }
    private(set) var codeRequest: CodeRequest?
    @ObservationIgnored private var codeReply: CheckedContinuation<String?, Never>?
    /// Screens able to show the question, front-most last.
    var presenters: [UUID] = []

    @ObservationIgnored private let path = NWPathMonitor()
    @ObservationIgnored private var lastPath: NWPath?

    func report(_ reason: String?) { offlineReason = reason }
    func askToTrust(_ rejection: CertificateTrust.Rejection) { untrusted = rejection }

    /// Waits for the user's code; `nil` if they cancel.
    func askForCode(username: String, rejected: Bool) async -> String? {
        answerCode(nil)
        return await withCheckedContinuation {
            codeReply = $0
            codeRequest = CodeRequest(username: username, rejected: rejected)
        }
    }

    func answerCode(_ code: String?) {
        codeRequest = nil
        let reply = codeReply
        codeReply = nil
        reply?.resume(returning: code)
    }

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
