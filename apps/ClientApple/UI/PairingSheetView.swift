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

struct PairingSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable {
        case qrCode = "QR Code"
        case manual = "Manual"
    }

    @State private var mode: Mode = .qrCode
    @State private var qrURIText = ""
    @State private var manualInput = ManualPairingInput()
    @State private var errorMessage: String?
    @State private var isPairing = false
    @State private var scanResetToken = 0
    @State private var pairingTask: Task<Void, Never>?
    @State private var authState = PairingCloudflareAuthState()
    @State private var joinedHost: PairedHostRecord?
    @State private var updateNotice: String?

    var body: some View {
        NavigationStack {
            Group {
                if let joinedHost {
                    joinedHostSection(joinedHost)
                } else {
                    pairingContent
                }
            }
            .navigationTitle("Pair Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(joinedHost == nil ? "Close" : "Done") {
                        cancelPairing()
                        dismiss()
                    }
                }
            }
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
    }

    private var pairingContent: some View {
        VStack(spacing: 16) {
            Picker("Pairing Method", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            if case let .pairing(provisionalSAS) = store.connectionState {
                provisionalSASBanner(provisionalSAS)
            }

            if let updateNotice {
                PairingUpdateNoticeView(message: updateNotice)
                    .padding(.horizontal)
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
                .padding(.horizontal)
            } else if let errorMessage {
                VStack(spacing: 6) {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                    if let pendingPrompt = authState.pendingRetryPrompt {
                        Button("Configure Cloudflare Access (\(pendingPrompt.hostname))") {
                            authState.openPendingRetryPrompt()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal)
            }

            if mode == .qrCode {
                qrPairingSection
            } else {
                manualPairingForm
            }
        }
    }

    private func provisionalSASBanner(_ sas: String?) -> some View {
        VStack(spacing: 6) {
            Text(sas == nil ? "Completing Noise pairing..." : "Confirm Code on Mac")
                .font(.caption.weight(.semibold))
            if let sas {
                Text(sas)
                    .font(.title2.monospacedDigit().bold())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    private var qrPairingSection: some View {
        VStack(spacing: 14) {
            QRCameraScannerView(
                resetToken: scanResetToken,
                onScannedCode: { code in
                    submitQRURI(code)
                },
                onCameraError: { error in
                    errorMessage = error.userMessage
                }
            )
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)

            VStack(alignment: .leading, spacing: 8) {
                Text("Or paste a pairing URI")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("vetro://pair?...", text: $qrURIText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                Button("Pair from URI") {
                    submitQRURI(qrURIText)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPairing || qrURIText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal)
            Spacer()
        }
    }

    private var manualPairingForm: some View {
        Form {
            Section("Mac Endpoint") {
                TextField("Host IP, cf://..., or cfq://...", text: $manualInput.hostAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Port (optional for cf:// / cfq://)", text: $manualInput.portString)
                    .keyboardType(.numberPad)
                TextField("Display Name (optional)", text: $manualInput.hostName)
            }
            Section("One-Time Noise Credentials") {
                TextField("Host Public Key (base64url)", text: $manualInput.hostPublicKeyBase64URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Pre-Shared Key (base64url)", text: $manualInput.preSharedKeyBase64URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                if let cfHostname = parsedManualCloudflareHostname {
                    Button("Configure Cloudflare Access") {
                        authState.openManualConfiguration(
                            forHostname: cfHostname,
                            currentManualInput: manualInput
                        )
                    }
                }
                Button(isPairing ? "Waiting for Mac Approval..." : "Pair Manually") {
                    submitManualPairing(manualInput)
                }
                .disabled(isPairing)
            }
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

private extension PairingSheetView {
    func joinedHostSection(_ host: PairedHostRecord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Paired with \(host.hostName)", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.primary)
            TailnetJoinCardView(
                store: store,
                reach: store.tailnetReach(for: host),
                hostName: host.hostName,
                retryHost: host,
                onUpgrade: openUpgrade
            )
            Spacer()
        }
        .padding()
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
