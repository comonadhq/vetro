import SwiftUI

private let palette = KitPalette.standard

struct ManualPairingView: View {
    let attempt: PairingAttempt
    let notices: PairingNotices
    let onPair: (PairingAuthRetrySource) -> Void

    @State private var input = ManualPairingInput()
    @State private var showsValues = false

    private var needsPort: Bool {
        let address = input.hostAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return !address.isEmpty && !address.contains("://")
    }

    private var cloudflareHostname: String? {
        guard let route = try? QRScannerAdapter.parseTransportRoute(input.hostAddress),
              case let .cloudflareNamedTunnel(hostname) = route
        else {
            return nil
        }
        return hostname
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                notices
            }
            .frame(maxWidth: KitMetrics.sheetWidth)
            .padding(.horizontal, KitMetrics.rowInset)
            KitScrollPage {
                pasteSection
                valuesCard
                if showsValues {
                    addressSection
                    keysSection
                    KitPrimaryButton(title: attempt.isRunning ? "Pairing..." : "Pair Manually") {
                        onPair(.manual(input))
                    }
                    .disabled(attempt.isRunning)
                }
            }
        }
    }

    private var pasteSection: some View {
        KitSection(
            header: "Paste the Link",
            footer: "A copied link reaches this device only when both use the same Apple Account."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("In Vetro on your Mac, click Copy Pairing Link. Then tap Paste here.")
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if attempt.isRunning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Pairing...").foregroundStyle(palette.textSecondary.color)
                    }
                    .frame(minHeight: 44)
                } else {
                    PasteButton(payloadType: String.self) { texts in
                        if let link = texts.first {
                            onPair(.link(link.trimmingCharacters(in: .whitespacesAndNewlines)))
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .tint(KitTint.blue.color)
                    .accessibilityIdentifier("pairing.paste")
                }
            }
            .padding(KitMetrics.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var valuesCard: some View {
        KitCard {
            KitRow(title: "Type Each Value", action: { showsValues.toggle() }, trailing: {
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.color)
                    .rotationEffect(.degrees(showsValues ? 180 : 0))
                    .accessibilityHidden(true)
            })
            .accessibilityValue(showsValues ? Text("Expanded") : Text("Collapsed"))
            .accessibilityIdentifier("pairing.values")
        }
    }

    private var addressSection: some View {
        KitSection(header: "Mac", footer: "Copy the whole address from the manual details in Vetro for Mac.") {
            KitFieldRow(title: "Address") {
                TextField("Address", text: $input.hostAddress, prompt: Text(verbatim: "lan://192.168.1.20:47800"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if needsPort {
                KitFieldRow(title: "Port") {
                    TextField("Port", text: $input.portString, prompt: Text("Number"))
                        .keyboardType(.numberPad)
                }
            }
            KitFieldRow(title: "Name") {
                TextField("Name", text: $input.hostName, prompt: Text("Optional"))
            }
            if let cloudflareHostname {
                KitActionRow(title: VetroFunction.cloudflareSignIn.title) {
                    attempt.auth.openManualConfiguration(forHostname: cloudflareHostname, currentManualInput: input)
                }
            }
        }
    }

    private var keysSection: some View {
        KitSection(
            header: "Pairing Keys",
            footer: "Your Mac shows both keys in its manual details. The One-Time Key works one time."
        ) {
            keyField("Mac Key", text: $input.hostPublicKeyBase64URL)
            keyField("One-Time Key", text: $input.preSharedKeyBase64URL)
        }
    }

    private func keyField(_ title: LocalizedStringResource, text: Binding<String>) -> some View {
        KitFieldRow(title: title) {
            TextField(String(localized: title), text: text, prompt: Text("Paste it from your Mac"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}
