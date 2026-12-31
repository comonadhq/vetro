import Foundation
import Synchronization
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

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
        releaseFinish()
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
    private var isQuestionHeld = false
    private var questions: [CheckedContinuation<Void, Never>] = []
    private var startFailure: (error: DictationBackendError, once: Bool)?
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

    func holdMicrophoneQuestion() {
        lock.withLock { _ in isQuestionHeld = true }
    }

    var isMicrophoneUndecided: Bool {
        lock.withLock { _ in isQuestionHeld }
    }

    var isMicrophoneQuestionShown: Bool {
        lock.withLock { _ in !questions.isEmpty }
    }

    func answerMicrophoneQuestion(_ status: DictationPermissionStatus) {
        let waiting = lock.withLock { _ -> [CheckedContinuation<Void, Never>] in
            permission = status
            isQuestionHeld = false
            defer { questions = [] }
            return questions
        }
        waiting.forEach { $0.resume() }
    }

    func setStartError(_ error: DictationBackendError?, once: Bool = false) {
        lock.withLock { _ in startFailure = error.map { ($0, once) } }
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
        await withCheckedContinuation { continuation in
            let isHeld = lock.withLock { _ -> Bool in
                if isQuestionHeld { questions.append(continuation) }
                return isQuestionHeld
            }
            if !isHeld { continuation.resume() }
        }
        return lock.withLock { _ in permission }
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
                if let startFailure {
                    if startFailure.once { self.startFailure = nil }
                    return .failure(startFailure.error)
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
