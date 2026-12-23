import SwiftUI

private struct CertificatePrompt: ViewModifier {
    @State private var id = UUID()
    private let monitor = ConnectionMonitor.shared

    func body(content: Content) -> some View {
        content
            // Only the front-most screen can present, so each registers as it appears.
            .onAppear { monitor.presenters.append(id) }
            .onDisappear { monitor.presenters.removeAll { $0 == id } }
            .alert(title, isPresented: isPresented, presenting: monitor.untrusted) { rejection in
                Button(rejection.changed ? "Trust New Certificate" : "Trust",
                       role: rejection.changed ? .destructive : nil) {
                    CertificateTrust.trust(rejection)
                    monitor.untrusted = nil
                    Task { await monitor.retry() }
                }
                Button("Cancel", role: .cancel) { monitor.untrusted = nil }
            } message: { rejection in
                Text((rejection.changed
                      ? "The certificate of \(rejection.server) is not the one you approved. Someone may be intercepting the connection. Only continue if you replaced it."
                      : "\(rejection.server) uses a certificate this device cannot verify, such as the self-signed one TrueNAS ships with. Compare the fingerprint with your server's before trusting it.")
                     + "\n\nSHA-256:\n\(rejection.fingerprint)")
            }
    }

    private var title: String {
        monitor.untrusted?.changed == true ? "Certificate Has Changed" : "Unverified Certificate"
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { monitor.untrusted != nil && monitor.presenters.last == id },
                set: { _ in })
    }
}

extension View {
    func certificatePrompt() -> some View { modifier(CertificatePrompt()) }
}
