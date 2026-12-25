import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import TransportCore
@testable import VetroClient

actor GatedCloseSessionTransport: ClientTransportSession {
    private let welcomeFrame: WireFrame
    private let dialGate: LifecycleGate?
    private let closeGate: LifecycleGate?
    private let priorTransport: GatedCloseSessionTransport?
    private var pauseWelcome: Bool
    private let pauseSendUntilClose: Bool
    private var deliveredWelcome = false
    private var closed = false
    private var receiveContinuation: CheckedContinuation<Void, Never>?
    private var sendContinuation: CheckedContinuation<Void, Never>?
    private var sendPaused = false
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []
    private var welcomeWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var closeCompleted = false
    private(set) var connectCallCount = 0
    private(set) var startedBeforePriorCloseCompleted = false
    private(set) var waitingForWelcome = false

    init(
        hostName: String,
        dialGate: LifecycleGate? = nil,
        closeGate: LifecycleGate? = nil,
        priorTransport: GatedCloseSessionTransport? = nil,
        pauseWelcome: Bool = false,
        pauseSendUntilClose: Bool = false,
        inputEnabled: Bool = true
    ) throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let payload = try ControlMessage.welcome(
            WelcomePayload(hostName: hostName, displays: [display], inputEnabled: inputEnabled)
        ).encode()
        welcomeFrame = try WireFrame(channel: .control, payload: payload)
        self.dialGate = dialGate
        self.closeGate = closeGate
        self.priorTransport = priorTransport
        self.pauseWelcome = pauseWelcome
        self.pauseSendUntilClose = pauseSendUntilClose
    }

    func waitUntilSendPaused() async {
        if sendPaused {
            return
        }
        await withCheckedContinuation { continuation in
            if sendPaused {
                continuation.resume()
            } else {
                sendWaiters.append(continuation)
            }
        }
    }

    func waitUntilAwaitingWelcome() async {
        if waitingForWelcome {
            return
        }
        await withCheckedContinuation { continuation in
            if waitingForWelcome {
                continuation.resume()
            } else {
                welcomeWaiters.append(continuation)
            }
        }
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        await recordDialStart()
        return "654321"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await recordDialStart()
        return "654321"
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await recordDialStart()
        return "654321"
    }

    private func recordDialStart() async {
        connectCallCount += 1
        if let priorTransport, await !priorTransport.closeCompleted {
            startedBeforePriorCloseCompleted = true
        }
        if let dialGate {
            await dialGate.enterAndWait()
        }
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {
        guard pauseSendUntilClose else {
            return
        }
        sendPaused = true
        for waiter in sendWaiters {
            waiter.resume()
        }
        sendWaiters.removeAll()
        if !closed {
            await withCheckedContinuation { continuation in
                if closed {
                    continuation.resume()
                } else {
                    sendContinuation = continuation
                }
            }
        }
        throw .connectionClosed
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if pauseWelcome {
            waitingForWelcome = true
            for waiter in welcomeWaiters {
                waiter.resume()
            }
            welcomeWaiters.removeAll()
        } else if !deliveredWelcome, !closed {
            deliveredWelcome = true
            return welcomeFrame
        }
        if !closed {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if closed || Task.isCancelled {
                        continuation.resume()
                    } else {
                        receiveContinuation = continuation
                    }
                }
            } onCancel: {
                Task { await self.wakeReceiver() }
            }
        }
        if !closed, !pauseWelcome, !deliveredWelcome {
            deliveredWelcome = true
            return welcomeFrame
        }
        throw .connectionClosed
    }

    func releaseWelcome() {
        pauseWelcome = false
        wakeReceiver()
    }

    private func wakeReceiver() {
        receiveContinuation?.resume()
        receiveContinuation = nil
    }

    func close() async {
        closed = true
        wakeReceiver()
        sendContinuation?.resume()
        sendContinuation = nil
        if let closeGate {
            await closeGate.enterAndWait()
        }
        closeCompleted = true
    }
}
