import Foundation
import Synchronization
@testable import VetroClient

@MainActor
final class FakeClientPasteboard: ClientPasteboardAccessing {
    private var storedText: String?
    private(set) var readCount = 0
    private(set) var writeCount = 0
    private(set) var writtenValues: [String] = []

    init(initialText: String? = nil) {
        storedText = initialText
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

    func finishGracefully() async {
        state.withLock { $0.finishedCount += 1 }
        continuation.finish()
    }

    func cancelImmediately() async {
        state.withLock { $0.cancelledCount += 1 }
        continuation.finish()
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

    var latestSession: FakeDictationSession? {
        lock.withLock { _ in sessions.last }
    }

    var totalStarts: Int {
        lock.withLock { _ in startCallCount }
    }

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        lock.withLock { _ in permission }
    }

    func startSession(
        locale _: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        let shouldSuspend = lock.withLock { _ -> Bool in
            startCallCount += 1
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
