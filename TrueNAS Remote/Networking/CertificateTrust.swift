import CryptoKit
import Foundation

/// Decides which server certificates to accept. A certificate the system trusts is
/// accepted. Any other (TrueNAS ships self-signed) must be approved once by the
/// user, and is then pinned to that server.
nonisolated enum CertificateTrust {
    struct Rejection: Equatable, Sendable {
        let server: String          // host:port
        let fingerprint: String     // SHA-256 of the certificate
        let changed: Bool           // a different certificate was approved before
    }

    enum Decision: Equatable { case accept, untrusted, changed }

    static func decide(systemTrusts: Bool, fingerprint: String, pinned: String?) -> Decision {
        // A system-trusted certificate may be renewed freely, so it overrides an old pin.
        if systemTrusts || fingerprint == pinned { return .accept }
        return pinned == nil ? .untrusted : .changed
    }

    static func fingerprint(of certificate: Data) -> String {
        SHA256.hash(data: certificate).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    private static func account(_ server: String) -> String { "certificate." + server.lowercased() }

    static func pin(for server: String) -> String? { KeychainManager.load(key: account(server)) }
    static func trust(_ rejection: Rejection) {
        KeychainManager.save(rejection.fingerprint, for: account(rejection.server))
    }
    static func forget(_ server: String) { KeychainManager.delete(key: account(server)) }
}

/// Applies `CertificateTrust` to the WebSocket and remembers why it refused.
nonisolated final class CertificateDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var rejection: CertificateTrust.Rejection?

    func takeRejection() -> CertificateTrust.Rejection? {
        lock.withLock { defer { rejection = nil }; return rejection }
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = space.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let server = "\(space.host):\(space.port)"
        let fingerprint = CertificateTrust.fingerprint(of: SecCertificateCopyData(leaf) as Data)
        let decision = CertificateTrust.decide(systemTrusts: SecTrustEvaluateWithError(trust, nil),
                                               fingerprint: fingerprint,
                                               pinned: CertificateTrust.pin(for: server))
        if decision == .accept {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            lock.withLock {
                rejection = .init(server: server, fingerprint: fingerprint, changed: decision == .changed)
            }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
