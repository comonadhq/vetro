import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroClient

final class SwitchableKeychainBackend: ClientKeychainBackend, Sendable {
    private struct State: Sendable {
        var entries: [String: Data] = [:]
        var readError: ClientKeychainError?
        var nextReadError: ClientKeychainError?
        var readErrorHitCount = 0
    }

    private let state = Mutex(State())

    var readErrorHitCount: Int {
        state.withLock { $0.readErrorHitCount }
    }

    func setReadError(_ error: ClientKeychainError?) {
        state.withLock { $0.readError = error }
    }

    func setNextReadError(_ error: ClientKeychainError?) {
        state.withLock { $0.nextReadError = error }
    }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        try state.withLock { current throws(ClientKeychainError) in
            if let nextError = current.nextReadError {
                current.nextReadError = nil
                current.readErrorHitCount += 1
                throw nextError
            }
            if let error = current.readError {
                current.readErrorHitCount += 1
                throw error
            }
            return current.entries["\(service)::\(account)"]
        }
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        state.withLock { $0.entries["\(service)::\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        state.withLock { _ = $0.entries.removeValue(forKey: "\(service)::\(account)") }
    }
}

actor ControllableLaunchTransport: ClientTransportSession {
    private let shouldPauseDial: Bool
    private var dialStartedContinuation: CheckedContinuation<Void, Never>?
    private var dialStarted = false
    private var dialResumeContinuation: CheckedContinuation<Void, Error>?
    private var receiveContinuation: CheckedContinuation<Result<WireFrame, NetworkAdapterError>, Never>?
    private var queuedReceiveFrames: [WireFrame] = []
    private var receiveWaitingContinuation: CheckedContinuation<Void, Never>?
    private var isClosed = false
    private let onConnectRecord: @Sendable (String) -> Void

    init(pauseDial: Bool = false, onConnectRecord: @escaping @Sendable (String) -> Void) {
        shouldPauseDial = pauseDial
        self.onConnectRecord = onConnectRecord
    }

    func waitUntilDialStarted() async {
        if dialStarted {
            return
        }
        await withCheckedContinuation { continuation in
            dialStartedContinuation = continuation
        }
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(
        endpoint _: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await recordAndOptionallyPause(hostKeyHex: hostPublicKey.hexString)
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await recordAndOptionallyPause(hostKeyHex: hostPublicKey.hexString)
    }

    private func recordAndOptionallyPause(hostKeyHex: String) async throws(NetworkAdapterError) -> String {
        onConnectRecord(hostKeyHex)
        dialStarted = true
        dialStartedContinuation?.resume()
        dialStartedContinuation = nil
        if shouldPauseDial {
            do {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        self.dialResumeContinuation = continuation
                    }
                } onCancel: {
                    Task { await self.cancelPausedDial() }
                }
            } catch {
                throw .connectionClosed
            }
        }
        return "654-321"
    }

    func resumePausedDial() {
        dialResumeContinuation?.resume()
        dialResumeContinuation = nil
    }

    private func cancelPausedDial() {
        dialResumeContinuation?.resume(throwing: CancellationError())
        dialResumeContinuation = nil
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func waitUntilReceiving() async {
        if receiveContinuation != nil {
            return
        }
        await withCheckedContinuation { continuation in
            receiveWaitingContinuation = continuation
        }
    }

    func deliverIncomingFrame(_ frame: WireFrame) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: .success(frame))
        } else {
            queuedReceiveFrames.append(frame)
        }
    }

    func deliverReceiveError(_ error: NetworkAdapterError) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: .failure(error))
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !queuedReceiveFrames.isEmpty {
            return queuedReceiveFrames.removeFirst()
        }
        if isClosed {
            throw .connectionClosed
        }
        let result = await withCheckedContinuation { continuation in
            receiveContinuation = continuation
            receiveWaitingContinuation?.resume()
            receiveWaitingContinuation = nil
        }
        return try result.get()
    }

    func close() async {
        isClosed = true
        cancelPausedDial()
        receiveWaitingContinuation?.resume()
        receiveWaitingContinuation = nil
        receiveContinuation?.resume(returning: .failure(.connectionClosed))
        receiveContinuation = nil
    }
}

actor ControlledBiometricPort: BiometricAuthPort {
    private var nextOutcome: BiometricAuthOutcome = .authenticated
    private var pauseAuth = false
    private var authStarted = false
    private var authStartedWaiter: CheckedContinuation<Void, Never>?
    private var pendingContinuation: CheckedContinuation<BiometricAuthOutcome, Never>?

    nonisolated func canEvaluateBiometrics() -> Bool {
        true
    }

    func configure(outcome: BiometricAuthOutcome, pause: Bool = false) {
        nextOutcome = outcome
        pauseAuth = pause
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        authStarted = true
        authStartedWaiter?.resume()
        authStartedWaiter = nil
        guard pauseAuth else {
            return nextOutcome
        }
        return await withCheckedContinuation { continuation in
            pendingContinuation = continuation
        }
    }

    func waitUntilAuthStarted() async {
        if authStarted {
            authStarted = false
            return
        }
        await withCheckedContinuation { continuation in
            authStartedWaiter = continuation
        }
        authStarted = false
    }

    func resolve(with outcome: BiometricAuthOutcome) {
        pendingContinuation?.resume(returning: outcome)
        pendingContinuation = nil
    }
}

final class SurfaceLaunchRecorder: Sendable {
    let dialedHostKeys = Mutex<[String]>([])
    let reloadCount = Mutex<Int>(0)
    let lastTransport = Mutex<ControllableLaunchTransport?>(nil)
}

@MainActor
struct SurfaceLaunchTestHarness {
    let store: WorkspaceStore
    let snapshotBackend: InMemoryWidgetSnapshotBackend
    let biometrics: ControlledBiometricPort
    let recorder: SurfaceLaunchRecorder

    var dialedHostKeys: [String] {
        recorder.dialedHostKeys.withLock { $0 }
    }

    var reloadCount: Int {
        recorder.reloadCount.withLock { $0 }
    }

    var lastTransport: ControllableLaunchTransport? {
        recorder.lastTransport.withLock { $0 }
    }
}
