import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
enum TestWindowLease {
    private static var locked = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func withWindow<T>(
        frame: CGRect,
        _ body: @MainActor (UIWindow) async throws -> T
    ) async throws -> T {
        if locked {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        locked = true
        defer {
            if waiters.isEmpty {
                locked = false
            } else {
                waiters.removeFirst().resume()
            }
        }
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        return try await body(window)
    }
}

actor GatedOrderTransport: ClientTransportSession {
    private typealias Inbound = Result<WireFrame, NetworkAdapterError>

    private(set) var sentInputEvents: [InputEvent] = []
    private(set) var sentSurfaceInputs: [SurfaceInput] = []
    private(set) var closed = false
    private let shouldPauseFirstInput: Bool
    private var initialFramesQueued = false
    private var inboundQueue: [Inbound] = []
    private var nextVideoSequence: UInt64 = 1
    private var pausedFirstInput = false
    private var firstInputPauseWaiter: CheckedContinuation<Void, Never>?
    private var firstInputResumeGate: CheckedContinuation<Void, Never>?
    private var receiveContinuation: CheckedContinuation<Inbound, Never>?

    init(pauseFirstInput: Bool = true) {
        shouldPauseFirstInput = pauseFirstInput
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if frame.channel == .control,
           let control = try? ControlMessage.decode(frame.payload),
           case .requestKeyframe = control,
           let keyframe = try? TestVideoEncoderHelper.makeVideoWireFrame(
               surfaceRevision: 1,
               sequence: nextVideoSequence,
               isKeyframe: true
           ) {
            nextVideoSequence &+= 1
            enqueueInbound(keyframe)
            return
        }
        guard frame.channel == .input, let surfaceInput = try? SurfaceInput.decode(frame.payload) else {
            return
        }
        sentInputEvents.append(surfaceInput.event)
        sentSurfaceInputs.append(surfaceInput)
        if shouldPauseFirstInput, !pausedFirstInput {
            pausedFirstInput = true
            firstInputPauseWaiter?.resume()
            firstInputPauseWaiter = nil
            await withCheckedContinuation { continuation in
                firstInputResumeGate = continuation
            }
        }
    }

    func enqueueInbound(_ frame: WireFrame) {
        deliverInbound(.success(frame))
    }

    private func deliverInbound(_ inbound: Inbound) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: inbound)
        } else {
            inboundQueue.append(inbound)
        }
    }

    func waitUntilFirstInputPaused() async {
        if pausedFirstInput {
            return
        }
        await withCheckedContinuation { continuation in
            firstInputPauseWaiter = continuation
        }
    }

    func resumeFirstInput() {
        firstInputResumeGate?.resume()
        firstInputResumeGate = nil
    }

    func simulateTransportDrop() {
        deliverInbound(.failure(.connectionClosed))
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !initialFramesQueued {
            initialFramesQueued = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
            let payload = (try? ControlMessage.welcome(
                WelcomePayload(hostName: "Gated Mac", displays: [display], inputEnabled: true)
            ).encode()) ?? Data()
            if let frame = try? WireFrame(channel: .control, payload: payload) {
                inboundQueue.append(.success(frame))
            }
            if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                inboundQueue.append(contentsOf: surfaceFrames.map(Inbound.success))
            }
        }
        if !inboundQueue.isEmpty {
            return try inboundQueue.removeFirst().get()
        }
        let inbound: Inbound = await withCheckedContinuation { continuation in
            receiveContinuation = continuation
        }
        return try inbound.get()
    }

    func close() async {
        closed = true
        resumeFirstInput()
        receiveContinuation?.resume(returning: .failure(.connectionClosed))
        receiveContinuation = nil
    }
}

actor GatedPairingTransport: ClientTransportSession {
    private(set) var pairCallCount = 0
    private(set) var connectCallCount = 0
    private(set) var closed = false
    private let pairError: NetworkAdapterError?
    private let pauseConnect: Bool
    private let pauseWelcome: Bool
    private var paused = false
    private var pauseWaiter: CheckedContinuation<Void, Never>?
    private var resumeGate: CheckedContinuation<Void, Never>?
    private var welcomeGate: CheckedContinuation<Void, Never>?
    private var welcomeReleased = false
    private var welcomeDelivered = false
    private var closeContinuation: CheckedContinuation<WireFrame, any Error>?

    init(pairError: NetworkAdapterError?, pauseConnect: Bool = false, pauseWelcome: Bool = false) {
        self.pairError = pairError
        self.pauseConnect = pauseConnect
        self.pauseWelcome = pauseWelcome
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        pairCallCount += 1
        if pairError != nil {
            paused = true
            pauseWaiter?.resume()
            pauseWaiter = nil
            await withCheckedContinuation { continuation in
                resumeGate = continuation
            }
            if let pairError {
                throw pairError
            }
        }
        return "333-444"
    }

    func waitUntilPairingPaused() async {
        if paused {
            return
        }
        await withCheckedContinuation { continuation in
            pauseWaiter = continuation
        }
    }

    func resumePairing() {
        resumeGate?.resume()
        resumeGate = nil
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        connectCallCount += 1
        return "333-444"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        connectCallCount += 1
        if pauseConnect {
            paused = true
            pauseWaiter?.resume()
            pauseWaiter = nil
            await withCheckedContinuation { continuation in
                resumeGate = continuation
            }
        }
        return "333-444"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func releaseWelcome() {
        welcomeReleased = true
        welcomeGate?.resume()
        welcomeGate = nil
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if pauseWelcome, !welcomeDelivered {
            if !welcomeReleased {
                await withCheckedContinuation { continuation in
                    welcomeGate = continuation
                }
            }
            welcomeDelivered = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
            let payload = (try? ControlMessage.welcome(
                WelcomePayload(hostName: "Saved Mac", displays: [display], inputEnabled: true)
            ).encode()) ?? Data()
            if let frame = try? WireFrame(channel: .control, payload: payload) {
                return frame
            }
        }
        if pauseWelcome {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    closeContinuation = continuation
                }
            } catch {
                throw .connectionClosed
            }
        }
        throw .connectionClosed
    }

    func close() async {
        closed = true
        releaseWelcome()
        closeContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        closeContinuation = nil
    }
}

final class CountingStoreKitClient: StoreKitBillingClient, Sendable {
    private struct State {
        var callCount = 0
        var verifiedEntitlements: [VerifiedEntitlement] = []
        var nextPurchaseResult: StoreKitPurchaseResult = .userCancelled
    }

    private let state = Mutex(State())

    var callCount: Int {
        state.withLock { $0.callCount }
    }

    func setVerifiedProductIDs(_ ids: Set<String>) {
        state.withLock {
            $0.verifiedEntitlements = ids.map { id in
                VerifiedEntitlement(
                    productID: id,
                    expirationDate: id == StoreKitProductID.personalYearly.rawValue ? .distantFuture : nil
                )
            }
        }
    }

    func setVerifiedEntitlements(_ entitlements: [VerifiedEntitlement]) {
        state.withLock { $0.verifiedEntitlements = entitlements }
    }

    func setNextPurchaseResult(_ result: StoreKitPurchaseResult) {
        state.withLock { $0.nextPurchaseResult = result }
    }

    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo] {
        state.withLock { $0.callCount += 1 }
        return ids.map { id in
            StoreKitProductInfo(
                id: id,
                displayName: id,
                displayPrice: id == StoreKitProductID.personalYearly.rawValue ? "$15.99" : "$39.99"
            )
        }
    }

    func storefrontCountryCode() async -> String? {
        state.withLock { $0.callCount += 1 }
        return nil
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        state.withLock { current in
            current.callCount += 1
            return current.verifiedEntitlements
        }
    }

    func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
        state.withLock { current in
            current.callCount += 1
            return current.nextPurchaseResult
        }
    }

    func syncAppStore() async throws {
        state.withLock { $0.callCount += 1 }
    }

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange _: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        state.withLock { $0.callCount += 1 }
        onReady()
        return Task {}
    }
}

final class LoopbackLANHostFixture: Sendable {
    let server: HostQuicServer
    let pairingURI: String
    let port: UInt16
    let receivedInputs = Mutex<[InputEvent]>([])

    private init(server: HostQuicServer, pairingURI: String, port: UInt16) {
        self.server = server
        self.pairingURI = pairingURI
        self.port = port
    }

    static func start(hostName: String = "MacBook Pro") async throws -> LoopbackLANHostFixture {
        let hostKey = NoisePrivateKey()
        let hostServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            configuration: HostQuicConfiguration(hostName: hostName, defaultInputEnabled: true)
        )
        let port = try await hostServer.listen()
        let ticket = await hostServer.beginPairing(mode: .qrCode)
        let uri = try PairingPayload(
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: [TransportRoute.localNetwork(host: "127.0.0.1", port: port).canonicalString],
            hostName: hostName
        ).encodeURI()
        let fixture = LoopbackLANHostFixture(server: hostServer, pairingURI: uri, port: port)
        await hostServer.setFrameHandler { [weak fixture] sessionID, action, server in
            switch action {
            case .acceptControl(.hello):
                let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
                if let payload = try? ControlMessage.welcome(
                       WelcomePayload(hostName: hostName, displays: [display], inputEnabled: true)
                   ).encode(),
                   let frame = try? WireFrame(channel: .control, payload: payload) {
                    try? await server.sendFrame(frame, forSession: sessionID)
                }
                if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                    for surfaceFrame in surfaceFrames {
                        try? await server.sendFrame(surfaceFrame, forSession: sessionID)
                    }
                }
            case let .acceptInput(surfaceInput):
                fixture?.receivedInputs.withLock { $0.append(surfaceInput.event) }
            default:
                break
            }
        }
        return fixture
    }

    func inputEvents() -> [InputEvent] {
        receivedInputs.withLock { $0 }
    }
}

extension [SessionAction] {
    func containsInput(_ expected: InputEvent) -> Bool {
        contains { action in
            if case let .acceptInput(input) = action {
                return input.event == expected
            }
            return false
        }
    }
}

actor MinimumTimeoutDrainTransport: ClientTransportSession {
    private(set) var receivedTimeoutSeconds: TimeInterval?

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        receivedTimeoutSeconds = timeoutSeconds
        let waitMs = max(1, Int64((timeoutSeconds * 1000).rounded()) - 5)
        try? await Task.sleep(for: .milliseconds(waitMs))
        throw Task.isCancelled ? NetworkAdapterError.requestTimedOut : .unauthorizedPeer
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {
        throw .connectionClosed
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {}
}
