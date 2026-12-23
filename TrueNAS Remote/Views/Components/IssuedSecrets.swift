import CoreImage.CIFilterBuiltins
import SwiftUI

/// Something the server tells only once, such as a new key.
nonisolated struct IssuedSecrets: Identifiable {
    let id = UUID()
    let title: String
    let items: [(label: String, value: String)]
    /// Text to show as a QR code as well.
    var qrCode: String?
}

/// Shows new secrets. It does not close by swiping, because they cannot be shown again.
struct IssuedSecretsView: View {
    let secrets: IssuedSecrets
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Copy this now. It cannot be shown again.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let text = secrets.qrCode, let image = Self.qrImage(text) {
                    Section {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 220).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: .infinity).accessibilityLabel("QR code")
                    } footer: { Text("Scan it with an authenticator app, or enter the key below.") }
                }
                ForEach(secrets.items, id: \.label) { item in
                    Section(item.label) {
                        Text(item.value).font(.callout.monospaced()).textSelection(.enabled).privacySensitive()
                            .accessibilityIdentifier("issuedSecret")
                        Button(copied == item.label ? "Copied" : "Copy", systemImage: copied == item.label ? "checkmark" : "doc.on.doc") {
                            // Other devices and later apps should not get at it.
                            UIPasteboard.general.setItems([["public.utf8-plain-text": item.value]],
                                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                            copied = item.label
                        }
                    }
                }
            }
            .tightTop()
            .navigationTitle(secrets.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }

    private static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
