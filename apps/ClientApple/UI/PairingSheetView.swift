import SwiftUI

enum PairingAuthRetrySource: Equatable, Sendable {
    case qrURI(String)
    case manual(ManualPairingInput)
}

struct PairingCloudflareAuthPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let hostname: String
    let retrySource: PairingAuthRetrySource?

    init(id: UUID = UUID(), hostname: String, retrySource: PairingAuthRetrySource?) {
        self.id = id
        self.hostname = hostname
        self.retrySource = retrySource
    }
}

struct PairingCloudflareAuthState: Equatable, Sendable {
    var presentedPrompt: PairingCloudflareAuthPrompt?
    var pendingRetryPrompt: PairingCloudflareAuthPrompt?

    mutating func clearAll() {
        presentedPrompt = nil
        pendingRetryPrompt = nil
    }

    mutating func recordAuthRequired(hostname: String, retrySource: PairingAuthRetrySource) {
        let prompt = PairingCloudflareAuthPrompt(hostname: hostname, retrySource: retrySource)
        pendingRetryPrompt = prompt
        presentedPrompt = prompt
    }

    mutating func openPendingRetryPrompt() {
        guard let pending = pendingRetryPrompt else {
            return
        }
        let freshPresentation = PairingCloudflareAuthPrompt(
            hostname: pending.hostname,
            retrySource: pending.retrySource
        )
        pendingRetryPrompt = freshPresentation
        presentedPrompt = freshPresentation
    }

    mutating func openManualConfiguration(forHostname hostname: String, currentManualInput: ManualPairingInput) {
        let retrySource: PairingAuthRetrySource? = if let pending = pendingRetryPrompt,
                                                      pending.hostname.lowercased() == hostname.lowercased(),
                                                      case let .manual(savedInput) = pending.retrySource,
                                                      savedInput == currentManualInput {
            .manual(savedInput)
        } else {
            nil
        }
        presentedPrompt = PairingCloudflareAuthPrompt(hostname: hostname, retrySource: retrySource)
    }

    mutating func dismissPresented() {
        presentedPrompt = nil
    }

    mutating func consumeRetryOnSave(for prompt: PairingCloudflareAuthPrompt) -> PairingAuthRetrySource? {
        guard presentedPrompt?.id == prompt.id else {
            return nil
        }
        presentedPrompt = nil
        guard let retrySource = prompt.retrySource else {
            if pendingRetryPrompt?.hostname.lowercased() == prompt.hostname.lowercased() {
                pendingRetryPrompt = nil
            }
            return nil
        }
        if pendingRetryPrompt?.id == prompt.id
            || (pendingRetryPrompt?.hostname.lowercased() == prompt.hostname.lowercased()
                && pendingRetryPrompt?.retrySource == retrySource) {
            pendingRetryPrompt = nil
        }
        return retrySource
    }
}

enum PairingSheetPage: Sendable {
    case scanner
    case manual
}

struct PairingSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var page: PairingSheetPage
    @State private var qrURIText = ""
    @State private var manualInput = ManualPairingInput()
    @State private var errorMessage: LocalizedStringResource?
    @State private var isPairing = false
    @State private var scanResetToken = 0
    @State private var pairingTask: Task<Void, Never>?
    @State private var authState = PairingCloudflareAuthState()
    @State private var joinedHost: PairedHostRecord?
    @State private var updateNotice: LocalizedStringResource?

    init(store: WorkspaceStore, startPage: PairingSheetPage = .scanner) {
        self.store = store
        _page = State(initialValue: startPage)
    }

    var body: some View {
        KitSheet(
            title: sheetTitle,
            subtitle: sheetSubtitle,
            onBack: joinedHost == nil && page == .manual ? { page = .scanner } : nil,
            onClose: {
                cancelPairing()
                dismiss()
            },
            content: {
                if let joinedHost {
                    joinedHostPage(joinedHost)
                } else {
                    switch page {
                    case .scanner: scannerPage
                    case .manual: manualPage
                    }
                }
            }
        )
        .onDisappear {
            cancelPairing()
        }
        .onChange(of: store.pendingTailnetPairingStep()) { _, step in
            resumePendingTailnetPairing(step)
        }
        .sheet(
            item: Binding(
                get: { authState.presentedPrompt },
                set: { newValue in
                    if newValue == nil {
                        authState.dismissPresented()
                    } else {
                        authState.presentedPrompt = newValue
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
        guard joinedHost == nil else {
            return "Paired"
        }
        return switch page {
        case .scanner: "Pair Mac"
        case .manual: "Enter Details"
        }
    }

    private var sheetSubtitle: LocalizedStringResource? {
        guard joinedHost == nil else {
            return nil
        }
        return switch page {
        case .scanner: "Open Pair Device in Vetro for Mac on your Mac, then scan its code."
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
        let retry = authState.consumeRetryOnSave(for: prompt)
        if retry != nil {
            errorMessage = nil
        }
        switch retry {
        case let .qrURI(uri):
            submitQRURI(uri)
        case let .manual(savedInput):
            submitManualPairing(savedInput)
        case nil:
            break
        }
    }

    private func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
    }

    private func handlePairingError(
        _ error: ClientPairingError,
        retrySource: PairingAuthRetrySource
    ) {
        if Task.isCancelled {
            return
        }
        switch error {
        case .tierLimitReached, .routeNeedsPersonal:
            dismiss()
            return
        case .cameraPermissionDenied, .invalidQRCode, .invalidManualInput, .expiredPayload, .persistenceFailed,
             .transportFailed, .tailnetPeerDenied, .cloudflareAccessRequired, .hostAppOutdated, .clientAppOutdated:
            break
        }
        if error == .hostAppOutdated || error == .clientAppOutdated {
            updateNotice = error.userMessage
            scanResetToken &+= 1
            return
        }
        if case let .cloudflareAccessRequired(hostname, _) = error {
            authState.recordAuthRequired(hostname: hostname, retrySource: retrySource)
        }
        errorMessage = error.userMessage
        scanResetToken &+= 1
    }

    private func submitQRURI(_ rawURI: String) {
        guard !isPairing else {
            return
        }
        errorMessage = nil
        updateNotice = nil
        authState.clearAll()
        isPairing = true
        pairingTask = Task {
            defer {
                isPairing = false
                pairingTask = nil
            }
            do throws(ClientPairingError) {
                let record = try await store.pairWithQRURI(rawURI)
                finishPairing(record)
            } catch {
                handlePairingError(error, retrySource: .qrURI(rawURI))
            }
        }
    }

    private func submitManualPairing(_ input: ManualPairingInput) {
        guard !isPairing else {
            return
        }
        errorMessage = nil
        authState.clearAll()
        isPairing = true
        pairingTask = Task {
            defer {
                isPairing = false
                pairingTask = nil
            }
            do throws(ClientPairingError) {
                _ = try await store.pairWithManualInput(input)
                dismiss()
            } catch {
                handlePairingError(error, retrySource: .manual(input))
            }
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
                    QRCameraScannerView(
                        resetToken: scanResetToken,
                        onScannedCode: { code in
                            submitQRURI(code)
                        },
                        onCameraError: { error in
                            errorMessage = error.userMessage
                        }
                    )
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
                page = .manual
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
                    submitQRURI(qrURIText)
                }
                .disabled(isPairing || qrURIText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                        authState.openManualConfiguration(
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
            KitPrimaryButton(title: isPairing ? "Waiting for Mac Approval..." : "Pair Manually") {
                submitManualPairing(manualInput)
            }
            .disabled(isPairing)
        }
    }

    @ViewBuilder var pairingNotices: some View {
        if case let .pairing(provisionalSAS) = store.connectionState {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
                    title: provisionalSAS == nil ? "Completing Noise pairing..." : "Confirm Code on Mac"
                ) {
                    if let provisionalSAS {
                        Text(verbatim: provisionalSAS)
                            .font(.title2.monospacedDigit().bold())
                            .foregroundStyle(palette.textPrimary.color)
                    }
                }
            }
        }
        if let updateNotice {
            PairingUpdateNoticeView(message: updateNotice)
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
        } else if let errorMessage {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .red),
                    title: errorMessage
                )
                if let pendingPrompt = authState.pendingRetryPrompt {
                    KitActionRow(title: "Configure Cloudflare Access (\(pendingPrompt.hostname))") {
                        authState.openPendingRetryPrompt()
                    }
                }
            }
        }
    }

    func joinedHostPage(_ host: PairedHostRecord) -> some View {
        KitScrollPage {
            VStack(spacing: 6) {
                KitGlyphTile(systemImage: "laptopcomputer", tint: .green, size: 64)
                    .padding(.bottom, 6)
                Text(verbatim: host.hostName)
                    .font(.title2.bold())
                    .foregroundStyle(palette.textPrimary.color)
                if let address = host.endpoints.first {
                    Text(verbatim: address)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(palette.textSecondary.color)
                        .textSelection(.enabled)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            TailnetJoinCardView(
                store: store,
                reach: store.tailnetReach(for: host),
                hostName: host.hostName,
                retryHost: host,
                onUpgrade: openUpgrade
            )
        }
    }

    func openUpgrade(_ reason: UpgradePromptReason) {
        store.upgradePromptReason = reason
        dismiss()
    }

    func finishPairing(_ record: PairedHostRecord) {
        let reach = store.tailnetReach(for: record)
        guard TailnetJoinCard(reach: reach, hostName: record.hostName, isStalled: false) != nil else {
            dismiss()
            return
        }
        joinedHost = record
    }

    func resumePendingTailnetPairing(_ step: PendingTailnetPairingStep?) {
        guard let pending = store.pendingTailnetPairing else {
            return
        }
        switch step {
        case .pair:
            store.pendingTailnetPairing = nil
            submitQRURI(pending.uri)
        case .rescan:
            store.pendingTailnetPairing = nil
            errorMessage = "Sign-in took longer than the pairing code lasts. Scan the new code on your Mac."
            scanResetToken &+= 1
        case .waitForReach, nil:
            break
        }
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
