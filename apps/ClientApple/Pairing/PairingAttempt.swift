import Foundation
import Observation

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

enum PairingEnd: Equatable, Sendable {
    case paired(PairedHostRecord)
    case needsPersonal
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

@MainActor
@Observable
final class PairingAttempt {
    private(set) var isRunning = false
    private(set) var errorMessage: LocalizedStringResource?
    private(set) var updateNotice: LocalizedStringResource?
    private(set) var scan = PairingScan.looking
    var auth = PairingCloudflareAuthState()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var deadCodes: Set<String> = []

    func scanned(
        _ code: String,
        in store: WorkspaceStore,
        onEnd: @escaping @MainActor (PairingEnd) -> Void
    ) {
        guard scan == .looking, !needsTap(in: store), !deadCodes.contains(code) else {
            return
        }
        start(.qrURI(code), in: store, onEnd: onEnd)
    }

    func start(
        _ source: PairingAuthRetrySource,
        in store: WorkspaceStore,
        onEnd: @escaping @MainActor (PairingEnd) -> Void
    ) {
        guard !isRunning else {
            return
        }
        errorMessage = nil
        updateNotice = nil
        auth.clearAll()
        scan = .stopped
        isRunning = true
        task = Task {
            let result = await Self.pair(source, in: store)
            isRunning = false
            guard !Task.isCancelled else {
                return
            }
            task = nil
            switch result {
            case let .success(record): onEnd(.paired(record))
            case .failure(.tierLimitReached), .failure(.routeNeedsPersonal): onEnd(.needsPersonal)
            case let .failure(error): show(error, after: source)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func askForNewCode(after deadCode: String, because message: LocalizedStringResource) {
        deadCodes.insert(deadCode)
        errorMessage = message
        scan = .looking
    }

    func showCameraError(_ message: LocalizedStringResource) {
        errorMessage = message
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
        errorMessage = nil
        if !isRunning {
            scan = .looking
        }
    }

    func changePage() {
        errorMessage = nil
    }

    func notice(on page: PairingSheetPage, waiting: PendingTailnetPairing?) -> LocalizedStringResource? {
        switch page {
        case .scanner: waiting?.reason.userMessage ?? errorMessage
        case .manual: errorMessage ?? waiting?.reason.userMessage
        }
    }

    private static func pair(
        _ source: PairingAuthRetrySource,
        in store: WorkspaceStore
    ) async -> Result<PairedHostRecord, ClientPairingError> {
        do throws(ClientPairingError) {
            return switch source {
            case let .qrURI(uri): try await .success(store.pairWithQRURI(uri))
            case let .manual(input): try await .success(store.pairWithManualInput(input))
            }
        } catch {
            return .failure(error)
        }
    }

    private func show(_ error: ClientPairingError, after source: PairingAuthRetrySource) {
        scan = .waitingForTap
        guard error != .hostAppOutdated, error != .clientAppOutdated else {
            updateNotice = error.userMessage
            return
        }
        if case let .cloudflareAccessRequired(hostname, _) = error {
            auth.recordAuthRequired(hostname: hostname, retrySource: source)
        }
        switch source {
        case let .qrURI(code) where error.isDeadCode:
            askForNewCode(after: code, because: error.userMessage)
        case .qrURI:
            errorMessage = error.userMessage
        case .manual:
            errorMessage = error.sentence(forTypedDetails: true)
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
