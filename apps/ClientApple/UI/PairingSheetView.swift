import SwiftUI

private let palette = KitPalette.standard

enum PairingSheetPage: Sendable {
    case scanner
    case manual
}

struct PairingSheetView: View {
    let store: WorkspaceStore
    let macName: String?
    let onPaired: @MainActor (PairedHostRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var page: PairingSheetPage
    @State private var attempt: PairingAttempt
    @State private var camera: CameraAccess
    @State private var typedDetails: ManualPairingInput
    @State private var showsTypedDetails: Bool

    init(
        store: WorkspaceStore,
        macName: String? = nil,
        startPage: PairingSheetPage = .scanner,
        camera: CameraAccess = .now,
        attempt: PairingAttempt = PairingAttempt(successTime: .milliseconds(600)),
        onPaired: @escaping @MainActor (PairedHostRecord) -> Void
    ) {
        self.store = store
        self.macName = macName
        self.onPaired = onPaired
        let draft = store.leftPages.pairing
        _page = State(initialValue: draft == nil ? startPage : .manual)
        _typedDetails = State(initialValue: draft?.input ?? ManualPairingInput())
        _showsTypedDetails = State(initialValue: draft?.showsValues ?? false)
        _camera = State(initialValue: camera)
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
                case .manual:
                    ManualPairingView(
                        attempt: attempt,
                        notices: notices,
                        input: $typedDetails,
                        showsValues: $showsTypedDetails,
                        onPair: pair
                    )
                }
            }
        )
        .presentationSizing(.form)
        .onChange(of: draft, initial: true) { store.leftPages.pairing = draft }
        .task {
            if camera == .asking {
                camera = await CameraAccess.answer()
            }
            store.askForLocalNetwork()
        }
        .onDisappear {
            attempt.cancel()
        }
        .onChange(of: store.isSceneActive) { _, isActive in
            if isActive, camera != .asking {
                camera = .now
            }
        }
        .onChange(of: store.nearby.access) { _, access in
            if access == .allowed {
                attempt.tryAgainWithLocalNetwork(in: store, onPaired: onPaired)
            }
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

    private var draft: PairingDraft? {
        page == .manual ? PairingDraft(input: typedDetails, showsValues: showsTypedDetails) : nil
    }

    private var sheetTitle: LocalizedStringResource {
        switch page {
        case .scanner: "Pair Mac"
        case .manual: "Enter Details"
        }
    }

    private var sheetSubtitle: LocalizedStringResource? {
        guard page == .scanner, camera == .ready || camera == .asking else {
            return nil
        }
        guard attempt.foundMac == nil else {
            return attempt.isFromCamera ? "Vetro read the code." : nil
        }
        return macName.map { "Point the camera at the code on \($0)." } ?? "Point the camera at the code on your Mac."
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
        attempt.start(source, in: store, onPaired: onPaired)
    }
}

private extension PairingSheetView {
    private var foundMac: ScannedMac? {
        attempt.foundMac.map { name in
            var mac = ScannedMac(name: name, isPaired: attempt.isPaired)
            if case let .pairing(digits) = store.connectionState { mac.digits = digits }
            return mac
        }
    }

    var scannerPage: some View {
        KitScrollPage {
            PairingScannerView(
                face: ScannerFace(camera: camera, needsTap: attempt.needsTap(in: store), found: foundMac),
                hasPicture: camera == .ready,
                onScannedCode: { attempt.scanned($0, in: store, onPaired: onPaired) },
                onCameraError: { attempt.showCameraError($0.userMessage) },
                onScanAgain: { attempt.lookAgain(in: store) },
                onPaste: { show(.manual) }
            )
            notices
            if foundMac == nil {
                Button {
                    show(.manual)
                } label: {
                    Text("Enter Details Instead")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }

    var notices: PairingNotices {
        PairingNotices(store: store, attempt: attempt, page: page)
    }

    func resumePendingTailnetPairing(_ step: PendingTailnetPairingStep?) {
        guard let pending = store.pendingTailnetPairing else {
            return
        }
        switch step {
        case .pair:
            store.pendingTailnetPairing = nil
            pair(pending.isPasted ? .link(pending.uri) : .qrURI(pending.uri))
        case .rescan:
            store.pendingTailnetPairing = nil
            attempt.askForNewCode(
                after: pending.uri,
                because: .progress(
                    pending.isPasted
                        ? "Signed in. Now copy the new pairing link on your Mac."
                        : "Signed in. Now scan the new code on your Mac."
                )
            )
        case .waitForReach, nil:
            break
        }
    }
}

struct PairingNotices: View {
    let store: WorkspaceStore
    let attempt: PairingAttempt
    let page: PairingSheetPage

    var body: some View {
        if page == .manual || attempt.foundMac == nil, case let .pairing(digits?) = store.connectionState {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
                    title: "Does your Mac show the same number?"
                ) {
                    Text(verbatim: digits)
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(palette.textPrimary.color)
                }
            }
        }
        if store.nearby.access == .asking {
            LocalNetworkQuestionLine()
        }
        if let updateNotice = attempt.updateNotice {
            PairingUpdateNoticeView(message: updateNotice)
        }
        switch attempt.notice(on: page, isWaitingForTailscale: store.pendingTailnetPairing != nil) {
        case let .failure(message): failureCard(message)
        case let .progress(message):
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: "checkmark", tint: .green), title: message)
            }
        case .localNetworkOff: LocalNetworkOffCard()
        case nil: EmptyView()
        }
        if let pending = store.pendingTailnetPairing,
           case let .waitForReach(reach)? = store.pendingTailnetPairingStep() {
            WaitingCodeCard(store: store, pending: pending, reach: reach)
        }
    }

    private func failureCard(_ message: LocalizedStringResource) -> some View {
        KitCard {
            KitRow(glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .red), title: message)
            if let pendingPrompt = attempt.auth.pendingRetryPrompt {
                KitActionRow(title: "Cloudflare Sign-In (\(pendingPrompt.hostname))") {
                    attempt.auth.openPendingRetryPrompt()
                }
            }
        }
    }
}
