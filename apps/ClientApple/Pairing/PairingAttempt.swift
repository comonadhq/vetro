import Foundation
import Observation

enum PairingAuthRetrySource: Equatable, Sendable {
    case qrURI(String)
    case link(String)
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

    mutating func recordAuthRequired(hostname: String, retrySource: PairingAuthRetrySource?) {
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

    mutating func forgetTypedRetry() {
        if let pending = pendingRetryPrompt, case .manual = pending.retrySource {
            pendingRetryPrompt = PairingCloudflareAuthPrompt(hostname: pending.hostname, retrySource: nil)
        }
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

struct PairingEntry: Equatable, Identifiable, Sendable {
    let id = UUID()
    var macName: String?
}

enum PairingScan: Equatable, Sendable {
    case looking
    case stopped
    case waitingForTap
}

enum PairingNotice: Equatable, Sendable {
    case failure(LocalizedStringResource)
    case progress(LocalizedStringResource)
    case localNetworkOff
}

extension PendingTailnetPairing {
    var newCodeNotice: PairingNotice {
        .progress(
            isPasted
                ? "Signed in. Now copy the new pairing link on your Mac."
                : "Signed in. Now scan the new code on your Mac."
        )
    }
}

@MainActor
@Observable
final class PairingAttempt {
    private(set) var isRunning = false
    private(set) var notice: PairingNotice?
    private(set) var foundMac: String?
    private(set) var isPaired = false
    private(set) var isFromCamera: Bool
    private(set) var updateNotice: LocalizedStringResource?
    private(set) var scan = PairingScan.looking
    var auth = PairingCloudflareAuthState()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var deadCodes: Set<String> = []
    @ObservationIgnored private var sourceForLater: PairingAuthRetrySource?
    private let successTime: Duration

    init(successTime: Duration = .zero, foundMac: String? = nil, isPaired: Bool = false) {
        self.successTime = successTime
        self.foundMac = foundMac
        self.isPaired = isPaired
        isFromCamera = foundMac != nil
    }

    var errorMessage: LocalizedStringResource? {
        if case let .failure(message) = notice { message } else { nil }
    }

    func scanned(
        _ code: String,
        in store: WorkspaceStore,
        onPaired: @escaping @MainActor (PairedHostRecord) -> Void
    ) {
        guard scan == .looking, !needsTap(in: store), !deadCodes.contains(code) else {
            return
        }
        start(.qrURI(code), in: store, onPaired: onPaired)
    }

    func start(
        _ source: PairingAuthRetrySource,
        in store: WorkspaceStore,
        onPaired: @escaping @MainActor (PairedHostRecord) -> Void
    ) {
        guard !isRunning else {
            return
        }
        notice = nil
        updateNotice = nil
        sourceForLater = source
        auth.clearAll()
        scan = .stopped
        isRunning = true
        isPaired = false
        foundMac = source.macName(at: store.clock())
        isFromCamera = source.isFromCamera
        task = Task {
            let result = await Self.pair(source, in: store)
            let isCurrent = sourceForLater != nil
            if result != .failure(.localNetworkOff) {
                sourceForLater = nil
            }
            if case .success = result, foundMac != nil, !Task.isCancelled {
                isPaired = true
                try? await Task.sleep(for: successTime)
            }
            isRunning = false
            guard !Task.isCancelled else {
                return
            }
            task = nil
            switch result {
            case let .success(record): onPaired(record)
            case let .failure(error): show(error, after: source, isCurrent: isCurrent)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        sourceForLater = nil
    }

    func detailsChanged() {
        sourceForLater = nil
        auth.forgetTypedRetry()
    }

    func tryAgainWithLocalNetwork(
        in store: WorkspaceStore,
        onPaired: @escaping @MainActor (PairedHostRecord) -> Void
    ) {
        if let sourceForLater {
            start(sourceForLater, in: store, onPaired: onPaired)
        } else if notice == .localNetworkOff {
            notice = nil
        }
    }

    func askForNewCode(after deadCode: String, because notice: PairingNotice) {
        deadCodes.insert(deadCode)
        self.notice = notice
        scan = .looking
    }

    func showCameraError(_ message: LocalizedStringResource) {
        notice = .failure(message)
    }

    func needsTap(in store: WorkspaceStore) -> Bool {
        switch scan {
        case .looking: store.pendingTailnetPairing != nil
        case .stopped: false
        case .waitingForTap: true
        }
    }

    func lookAgain(in store: WorkspaceStore) {
        store.pendingTailnetPairing = nil
        notice = nil
        sourceForLater = nil
        if !isRunning {
            scan = .looking
        }
    }

    func changePage() {
        notice = nil
        if sourceForLater?.isFromCamera == false {
            sourceForLater = nil
        }
    }

    func notice(on page: PairingSheetPage, isWaitingForTailscale: Bool) -> PairingNotice? {
        page == .scanner && isWaitingForTailscale && notice != .localNetworkOff ? nil : notice
    }

    private static func pair(
        _ source: PairingAuthRetrySource,
        in store: WorkspaceStore
    ) async -> Result<PairedHostRecord, ClientPairingError> {
        do throws(ClientPairingError) {
            return switch source {
            case let .qrURI(uri): try await .success(store.pairWithQRURI(uri))
            case let .link(uri): try await .success(store.pairWithQRURI(uri, isPasted: true))
            case let .manual(input): try await .success(store.pairWithManualInput(input))
            }
        } catch {
            return .failure(error)
        }
    }

    private static func sentence(for code: String) -> LocalizedStringResource? {
        URL(string: code)?.host() == MacSetupCard.downloadHost
            ? "This code opens the page of Vetro. On your Mac, click Back to the Code." : nil
    }

    private func show(_ error: ClientPairingError, after source: PairingAuthRetrySource, isCurrent: Bool) {
        scan = .waitingForTap
        foundMac = nil
        guard error != .hostAppOutdated, error != .clientAppOutdated else {
            updateNotice = error.userMessage
            return
        }
        if case let .cloudflareAccessRequired(hostname, _) = error {
            auth.recordAuthRequired(hostname: hostname, retrySource: isCurrent ? source : nil)
        }
        guard error != .localNetworkOff else {
            notice = .localNetworkOff
            return
        }
        switch source {
        case let .qrURI(code) where error.isDeadCode:
            askForNewCode(after: code, because: .failure(Self.sentence(for: code) ?? error.userMessage))
        case .qrURI:
            notice = .failure(error.userMessage)
        case .link:
            notice = .failure(error.linkSentence)
        case .manual:
            notice = .failure(error.sentence(forTypedDetails: true))
        }
    }
}

private extension PairingAuthRetrySource {
    var isFromCamera: Bool {
        if case .qrURI = self { true } else { false }
    }

    func macName(at now: Int64) -> String? {
        switch self {
        case let .qrURI(code), let .link(code):
            return try? QRScannerAdapter.parseQRURI(code, nowUnixSeconds: now).hostName
        case let .manual(input):
            let name = input.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? String(localized: "Mac") : name
        }
    }
}

private extension ClientPairingError {
    var isDeadCode: Bool {
        switch self {
        case .invalidQRCode, .expiredPayload: true
        default: false
        }
    }
}
