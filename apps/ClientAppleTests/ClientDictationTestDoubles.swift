import CoreProtocol
import Foundation
import Synchronization
@testable import VetroClient

@MainActor
final class FakeClientPasteboard: ClientPasteboardAccessing {
    private var storedText: String?
    private(set) var readCount = 0
    private(set) var writeCount = 0
    private(set) var writtenValues: [String] = []
    private(set) var writtenImages: [(type: ClipboardImageType, data: Data)] = []
    var image: (type: ClipboardImageType, data: Data)?

    init(initialText: String? = nil) {
        storedText = initialText
    }

    var changeCount = 0
    var duringCopy: (() async throws -> Void)?

    var imageType: ClipboardImageType? {
        image?.type
    }

    func copyImage(_ type: ClipboardImageType, into folder: URL) async throws -> URL {
        guard let image, image.type == type else {
            throw CocoaError(.fileReadUnknown)
        }
        try await duringCopy?()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "copied.\(type.fileExtension)")
        try image.data.write(to: url)
        return url
    }

    func writeImage(_ data: Data, type: ClipboardImageType) {
        writtenImages.append((type, data))
    }

    func readString() -> String? {
        readCount += 1
        return storedText
    }

    func writeString(_ text: String) {
        writeCount += 1
        storedText = text
        writtenValues.append(text)
    }

    func setLocalValueForTest(_ text: String?) {
        storedText = text
    }
}

final class FakeDictationSession: DictationTranscribingSession, @unchecked Sendable {
    private let continuation: AsyncStream<DictationStreamEvent>.Continuation
    let events: AsyncStream<DictationStreamEvent>
    private let state = Mutex<(finishedCount: Int, cancelledCount: Int)>((0, 0))
    private let heldFinish = Mutex<(isHeld: Bool, lastWords: String?)>((false, nil))

    init() {
        var captured: AsyncStream<DictationStreamEvent>.Continuation?
        events = AsyncStream { continuation in
            captured = continuation
        }
        guard let unwrapped = captured else {
            preconditionFailure("AsyncStream continuation unavailable")
        }
        continuation = unwrapped
    }

    var finishedCount: Int {
        state.withLock { $0.finishedCount }
    }

    var cancelledCount: Int {
        state.withLock { $0.cancelledCount }
    }

    func emit(_ event: DictationStreamEvent) {
        continuation.yield(event)
    }

    func holdFinish() {
        heldFinish.withLock { $0.isHeld = true }
    }

    func releaseFinish(lastWords: String? = nil) {
        heldFinish.withLock { $0 = (false, lastWords) }
    }

    func finishGracefully() async {
        let isFirst = state.withLock { state in
            state.finishedCount += 1
            return state.finishedCount == 1
        }
        guard isFirst else {
            return
        }
        while heldFinish.withLock(\.isHeld) {
            guard !Task.isCancelled else {
                return
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        if let lastWords = heldFinish.withLock(\.lastWords) {
            continuation.yield(.finalized(lastWords))
        }
        continuation.finish()
    }

    func cancelImmediately() async {
        state.withLock { $0.cancelledCount += 1 }
        continuation.finish()
    }
}

final class FakeDictationAssets: Sendable {
    struct State {
        var catalog = DictationCatalog(
            supported: ["en-US", "de-DE", "ja-JP"],
            installed: ["en-US"],
            phoneLanguage: "en-US"
        )
        var failure: DictationBackendError?
        var downloads: [String] = []
        var kept: [DictationLanguages] = []
        var released: [String] = []
        var progress: (@MainActor @Sendable (Int) -> Void)?
        var gates: [CheckedContinuation<Void, Never>] = []
    }

    let state = Mutex(State())

    func finish() {
        state.withLock { state in
            state.gates.isEmpty ? nil : state.gates.removeFirst()
        }?.resume()
    }

    func download(
        _ name: String,
        keeping chosen: DictationLanguages,
        onProgress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws(DictationBackendError) {
        await withCheckedContinuation { continuation in
            state.withLock {
                $0.downloads.append(name)
                $0.kept.append(chosen)
                $0.progress = onProgress
                $0.gates.append(continuation)
            }
        }
        if let failure = state.withLock(\.failure) {
            throw failure
        }
        state.withLock {
            $0.catalog = DictationCatalog(
                supported: $0.catalog.supported,
                installed: $0.catalog.installed.union([name]),
                phoneLanguage: $0.catalog.phoneLanguage
            )
        }
    }
}

final class FakeDictationBackend: OnDeviceDictationBackend, @unchecked Sendable {
    private let lock = Mutex(())
    private var permission: DictationPermissionStatus = .granted
    private var startError: DictationBackendError?
    private var sessions: [FakeDictationSession] = []
    private var startCallCount = 0
    private var microphoneOpenCount = 0
    private var preparationGate: CheckedContinuation<Void, Never>?
    private var preparationEntered: CheckedContinuation<Void, Never>?
    private var shouldSuspendDuringPreparation = false
    private var startedNames: [String] = []
    private var lastAuthorization: (@MainActor @Sendable () -> Bool)?
    let assets = FakeDictationAssets()

    func setPermission(_ status: DictationPermissionStatus) {
        lock.withLock { _ in permission = status }
    }

    func setStartError(_ error: DictationBackendError?) {
        lock.withLock { _ in startError = error }
    }

    func suspendNextStartDuringPreparation() {
        lock.withLock { _ in shouldSuspendDuringPreparation = true }
    }

    func waitUntilPreparationEntered() async {
        await withCheckedContinuation { continuation in
            let alreadyWaiting = lock.withLock { _ -> Bool in
                if preparationGate != nil {
                    return true
                }
                preparationEntered = continuation
                return false
            }
            if alreadyWaiting {
                continuation.resume()
            }
        }
    }

    func resumePreparation() {
        let gate = lock.withLock { _ -> CheckedContinuation<Void, Never>? in
            let current = preparationGate
            preparationGate = nil
            return current
        }
        gate?.resume()
    }

    var openedMicrophoneCount: Int {
        lock.withLock { _ in microphoneOpenCount }
    }

    @MainActor var isLastStartAuthorized: Bool {
        lock.withLock { _ in lastAuthorization }?() ?? false
    }

    var latestSession: FakeDictationSession? {
        lock.withLock { _ in sessions.last }
    }

    var startedLanguages: [String] {
        lock.withLock { _ in startedNames }
    }

    func catalog() async -> DictationCatalog {
        assets.state.withLock(\.catalog)
    }

    func download(
        _ name: String,
        keeping chosen: DictationLanguages,
        onProgress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws(DictationBackendError) {
        try await assets.download(name, keeping: chosen, onProgress: onProgress)
    }

    func release(_ name: String) async {
        assets.state.withLock { $0.released.append(name) }
    }

    var totalStarts: Int {
        lock.withLock { _ in startCallCount }
    }

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        lock.withLock { _ in permission }
    }

    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        let shouldSuspend = lock.withLock { _ -> Bool in
            startCallCount += 1
            startedNames.append(locale.identifier(.bcp47))
            lastAuthorization = isStillAuthorized
            let flag = shouldSuspendDuringPreparation
            shouldSuspendDuringPreparation = false
            return flag
        }
        if shouldSuspend {
            await withCheckedContinuation { continuation in
                let entered = lock.withLock { _ -> CheckedContinuation<Void, Never>? in
                    preparationGate = continuation
                    let waiter = preparationEntered
                    preparationEntered = nil
                    return waiter
                }
                entered?.resume()
            }
        }
        let openResult: Result<any DictationTranscribingSession, DictationBackendError> = await MainActor.run {
            guard !Task.isCancelled, isStillAuthorized() else {
                return .failure(.cancelled)
            }
            return lock.withLock { _ in
                if let startError {
                    return .failure(startError)
                }
                guard permission == .granted else {
                    return .failure(.permissionDenied)
                }
                microphoneOpenCount += 1
                let session = FakeDictationSession()
                sessions.append(session)
                return .success(session)
            }
        }
        return try openResult.get()
    }
}

struct StubDictationBiometricPort: BiometricAuthPort {
    let succeeds: Bool

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        succeeds ? .authenticated : .cancelled
    }
}

final class RecordingAudioSessionModeApplier: ClientAudioSessionModeApplying, @unchecked Sendable {
    private let lock = Mutex(())
    private var modes: [ClientAudioSessionMode] = []

    var appliedModes: [ClientAudioSessionMode] {
        lock.withLock { _ in modes }
    }

    func apply(_ mode: ClientAudioSessionMode) throws {
        lock.withLock { _ in modes.append(mode) }
    }
}
