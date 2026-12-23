import SwiftUI

/// The questions connecting can raise: whether to trust a certificate, and the two-factor code.
private struct CertificatePrompt: ViewModifier {
    @State private var id = UUID()
    @State private var code = ""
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
            .alert("Two-Factor Code", isPresented: asksForCode, presenting: monitor.codeRequest) { _ in
                TextField("Code", text: $code)
                    .textContentType(.oneTimeCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button("Sign In") {
                    let entered = code.filter { !$0.isWhitespace }
                    code = ""
                    monitor.answerCode(entered.isEmpty ? nil : entered)
                }
                Button("Cancel", role: .cancel) {
                    code = ""
                    monitor.answerCode(nil)
                }
            } message: { request in
                Text((request.rejected ? "That code was not accepted. If you have used it before, wait for the next one.\n\n" : "")
                     + "Enter the code for \(request.username) from your authenticator app.")
            }
    }

    private var title: String {
        monitor.untrusted?.changed == true ? "Certificate Has Changed" : "Unverified Certificate"
    }

    private var asksForCode: Binding<Bool> {
        Binding(get: { monitor.codeRequest != nil && monitor.presenters.last == id },
                set: { _ in })
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { monitor.untrusted != nil && monitor.presenters.last == id },
                set: { _ in })
    }
}

extension View {
    func connectionPrompts() -> some View { modifier(CertificatePrompt()) }
}
