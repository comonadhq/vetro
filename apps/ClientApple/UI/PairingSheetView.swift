import SwiftUI

enum PairingSheetPage: Sendable {
    case scanner
    case manual
}

struct PairingSheetView: View {
    let store: WorkspaceStore
    let macName: String?
    let onPaired: (PairedHostRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var page: PairingSheetPage
    @State private var qrURIText = ""
    @State private var manualInput = ManualPairingInput()
    @State private var attempt: PairingAttempt

    init(
        store: WorkspaceStore,
        macName: String? = nil,
        startPage: PairingSheetPage = .scanner,
        attempt: PairingAttempt = PairingAttempt(),
        onPaired: @escaping (PairedHostRecord) -> Void
    ) {
        self.store = store
        self.macName = macName
        self.onPaired = onPaired
        _page = State(initialValue: startPage)
        _attempt = State(initialValue: attempt)
    }

    var body: some View {
        KitSheet(
            title: sheetTitle,
            subtitle: sheetSubtitle,
            onBack: page == .manual ? { show(.scanner) } : nil,
            onClose: {
                attempt.cancel()
                dismiss()
            },
            content: {
                switch page {
                case .scanner: scannerPage
                case .manual: manualPage
                }
            }
        )
        .onDisappear {
            attempt.cancel()
        }
        .onChange(of: store.pendingTailnetPairingStep()) { _, step in
            resumePendingTailnetPairing(step)
        }
        .sheet(
            item: Binding(
                get: { attempt.auth.presentedPrompt },
                set: { newValue in
                    if newValue == nil {
                        attempt.auth.dismissPresented()
                    } else {
                        attempt.auth.presentedPrompt = newValue
                    }
                }
            )
        ) { prompt in
            CloudflareAuthSheetView(store: store, hostname: prompt.hostname) {
                handleCloudflareAuthSaved(for: prompt)
            }
        }
    }

    private var sheetTitle: LocalizedStringResource {
        switch page {
        case .scanner: "Pair Mac"
        case .manual: "Enter Details"
        }
    }

    private var sheetSubtitle: LocalizedStringResource {
        switch page {
        case .scanner:
            macName.map { "Open Pair Device in Vetro for Mac on \($0), then scan its code." }
                ?? "Open Pair Device in Vetro for Mac on your Mac, then scan its code."
        case .manual: "Copy each value from the manual details in Vetro for Mac."
        }
    }

    private var parsedManualCloudflareHostname: String? {
        guard let route = try? QRScannerAdapter.parseTransportRoute(manualInput.hostAddress),
              case let .cloudflareNamedTunnel(hostname) = route
        else {
            return nil
        }
        return hostname
    }

    private func handleCloudflareAuthSaved(for prompt: PairingCloudflareAuthPrompt) {
        if let retry = attempt.auth.consumeRetryOnSave(for: prompt) {
            pair(retry)
        }
    }

    private func show(_ next: PairingSheetPage) {
        attempt.changePage()
        page = next
    }

    private func pair(_ source: PairingAuthRetrySource) {
        attempt.start(source, in: store, onEnd: finish)
    }

    private func finish(_ end: PairingEnd) {
        switch end {
        case let .paired(record): onPaired(record)
        case .needsPersonal: dismiss()
        }
    }
}

private let palette = KitPalette.standard

private extension PairingSheetView {
    var scannerPage: some View {
        KitScrollPage {
            pairingNotices
            palette.card.color
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if attempt.needsTap(in: store) {
                        StoppedScannerView { attempt.lookAgain(in: store) }
                    } else {
                        QRCameraScannerView(
                            onScannedCode: { code in
                                attempt.scanned(code, in: store, onEnd: finish)
                            },
                            onCameraError: { error in
                                attempt.showCameraError(error.userMessage)
                            }
                        )
                    }
                }
                .overlay {
                    ViewfinderCorners()
                        .stroke(KitTint.blue.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .padding(24)
                        .accessibilityHidden(true)
                }
                .clipShape(.rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            Button {
                show(.manual)
            } label: {
                Text(QRCameraScannerView.manualEntryButtonTitle)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
    }

    var manualPage: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                pairingNotices
            }
            .frame(maxWidth: KitMetrics.sheetWidth)
            .padding(.horizontal, KitMetrics.rowInset)
            manualForm
        }
    }

    var manualForm: some View {
        KitScrollPage {
            KitSection(header: "Pairing Link", footer: "Paste the vetro://pair link from your Mac.") {
                KitFieldRow(title: "Link") {
                    TextField("Pairing Link", text: $qrURIText, prompt: Text(verbatim: "vetro://pair?..."))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                KitActionRow(title: "Pair from Link") {
                    pair(.qrURI(qrURIText))
                }
                .disabled(attempt.isRunning || qrURIText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            KitSection(header: "Mac", footer: "An IP address needs a port. A cf:// or cfq:// address needs no port.") {
                KitFieldRow(title: "Address") {
                    TextField("Address", text: $manualInput.hostAddress, prompt: Text(verbatim: "192.168.1.20"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                KitFieldRow(title: "Port") {
                    TextField("Port", text: $manualInput.portString, prompt: Text("Number"))
                        .keyboardType(.numberPad)
                }
                KitFieldRow(title: "Name") {
                    TextField("Name", text: $manualInput.hostName, prompt: Text("Optional"))
                }
                if let cfHostname = parsedManualCloudflareHostname {
                    KitActionRow(title: "Configure Cloudflare Access") {
                        attempt.auth.openManualConfiguration(
                            forHostname: cfHostname,
                            currentManualInput: manualInput
                        )
                    }
                }
            }
            KitSection(
                header: "Pairing Keys",
                footer: "Your Mac shows both keys in its manual details. The pre-shared key works one time."
            ) {
                KitFieldRow(title: "Host Key") {
                    TextField("Host Public Key", text: $manualInput.hostPublicKeyBase64URL, prompt: Text("Base64URL"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                KitFieldRow(title: "Pre-Shared Key") {
                    TextField("Pre-Shared Key", text: $manualInput.preSharedKeyBase64URL, prompt: Text("Base64URL"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            KitPrimaryButton(title: attempt.isRunning ? "Waiting for Mac Approval..." : "Pair Manually") {
                pair(.manual(manualInput))
            }
            .disabled(attempt.isRunning)
        }
    }

    @ViewBuilder var pairingNotices: some View {
        if case let .pairing(provisionalSAS) = store.connectionState {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
                    title: provisionalSAS == nil ? "Pairing..." : "Confirm Code on Mac"
                ) {
                    if let provisionalSAS {
                        Text(verbatim: provisionalSAS)
                            .font(.title2.monospacedDigit().bold())
                            .foregroundStyle(palette.textPrimary.color)
                    }
                }
            }
        }
        if let updateNotice = attempt.updateNotice {
            PairingUpdateNoticeView(message: updateNotice)
        }
        if let notice = attempt.notice(on: page, waiting: store.pendingTailnetPairing) {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .red),
                    title: notice
                )
                if notice == attempt.errorMessage, let pendingPrompt = attempt.auth.pendingRetryPrompt {
                    KitActionRow(title: "Configure Cloudflare Access (\(pendingPrompt.hostname))") {
                        attempt.auth.openPendingRetryPrompt()
                    }
                }
            }
        }
        if let pending = store.pendingTailnetPairing,
           case let .waitForReach(reach)? = store.pendingTailnetPairingStep() {
            TailnetJoinCardView(
                store: store,
                reach: reach,
                hostName: pending.hostName,
                retryHost: nil,
                onUpgrade: openUpgrade
            )
        }
    }

    func openUpgrade(_ reason: UpgradePromptReason) {
        store.upgradePromptReason = reason
        dismiss()
    }

    func resumePendingTailnetPairing(_ step: PendingTailnetPairingStep?) {
        guard let pending = store.pendingTailnetPairing else {
            return
        }
        switch step {
        case .pair:
            store.pendingTailnetPairing = nil
            pair(.qrURI(pending.uri))
        case .rescan:
            store.pendingTailnetPairing = nil
            attempt.askForNewCode(
                after: pending.uri,
                because: "Sign-in took longer than the pairing code lasts. Scan the new code on your Mac."
            )
        case .waitForReach, nil:
            break
        }
    }
}

private struct StoppedScannerView: View {
    let onScan: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            Button(action: onScan) {
                Text("Scan the Code")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.glassProminent)
            .tint(KitTint.blue.color)
            .controlSize(.large)
            .accessibilityIdentifier("pairing.scanButton")
        }
        .padding(KitMetrics.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm = min(rect.width, rect.height) * 0.16
        var path = Path()
        for (corner, horizontal, vertical) in [
            (CGPoint(x: rect.minX, y: rect.minY), arm, arm),
            (CGPoint(x: rect.maxX, y: rect.minY), -arm, arm),
            (CGPoint(x: rect.minX, y: rect.maxY), arm, -arm),
            (CGPoint(x: rect.maxX, y: rect.maxY), -arm, -arm)
        ] {
            path.move(to: CGPoint(x: corner.x, y: corner.y + vertical))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x + horizontal, y: corner.y))
        }
        return path
    }
}
