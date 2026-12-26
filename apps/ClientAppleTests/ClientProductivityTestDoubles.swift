import AVFoundation
import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

final class TestOneShotAudioBuffer: @unchecked Sendable {
    private let lock = Mutex(())
    private var buffer: AVAudioBuffer?

    init(_ buffer: AVAudioBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioBuffer? {
        lock.withLock { _ in
            let value = buffer
            buffer = nil
            return value
        }
    }
}

final class ClientManualClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        let offset: Duration

        func advanced(by duration: Duration) -> Self {
            Self(offset: offset + duration)
        }

        func duration(to other: Self) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private enum Registration {
        case cancelled
        case due([CheckedContinuation<Void, Never>])
        case waiting([CheckedContinuation<Void, Never>])
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        var sleepCount = 0
        var sleepWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state = Mutex(State())

    var now: Instant {
        state.withLock { $0.now }
    }

    var minimumResolution: Duration {
        .zero
    }

    var pendingSleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let registration = state.withLock { current -> Registration in
                    if Task.isCancelled {
                        return .cancelled
                    }
                    current.sleepCount += 1
                    let ready = current.sleepWaiters.filter { $0.count <= current.sleepCount }.map(\.continuation)
                    current.sleepWaiters.removeAll { $0.count <= current.sleepCount }
                    if deadline <= current.now {
                        return .due(ready)
                    }
                    current.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .waiting(ready)
                }
                switch registration {
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                case let .due(ready):
                    ready.forEach { $0.resume() }
                    continuation.resume()
                case let .waiting(ready):
                    ready.forEach { $0.resume() }
                }
            }
        } onCancel: {
            let removed = state.withLock { current -> Sleeper? in
                guard let idx = current.sleepers.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return current.sleepers.remove(at: idx)
            }
            removed?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { current -> [Sleeper] in
            current.now = current.now.advanced(by: duration)
            let due = current.sleepers.filter { $0.deadline <= current.now }
            current.sleepers.removeAll { $0.deadline <= current.now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }

    func waitForSleeps(_ count: Int) async {
        await withCheckedContinuation { continuation in
            let done = state.withLock { current -> Bool in
                if current.sleepCount >= count {
                    return true
                }
                current.sleepWaiters.append((count, continuation))
                return false
            }
            if done {
                continuation.resume()
            }
        }
    }
}

final class StubAudioDecoder: AudioPacketDecoding {
    private let decodedPackets = Mutex<[AudioFramePacket]>([])
    private let resetCalls = Mutex(0)

    var decodedCount: Int {
        decodedPackets.withLock { $0.count }
    }

    var resetCount: Int {
        resetCalls.withLock { $0 }
    }

    func decode(_ packet: AudioFramePacket) throws -> AVAudioPCMBuffer? {
        decodedPackets.withLock { $0.append(packet) }
        guard let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: 48000,
                  channels: 2,
                  interleaved: false
              ),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)
        else {
            return nil
        }
        buffer.frameLength = 960
        return buffer
    }

    func reset() {
        resetCalls.withLock { $0 += 1 }
    }
}

@MainActor
final class RecordingAudioSink: AudioOutputSink {
    private(set) var playedBufferCount = 0
    private(set) var stopAndDiscardCount = 0

    func play(_: AVAudioPCMBuffer) {
        playedBufferCount += 1
    }

    func stopAndDiscard() {
        stopAndDiscardCount += 1
    }
}

actor ProductivityTransportDouble: ClientTransportSession {
    private let hostInputEnabled: Bool
    private var initialSent = false
    private var isClosed = false
    private var inboundQueue: [WireFrame] = []
    private var receiveWaiter: CheckedContinuation<WireFrame, any Error>?
    private(set) var sentControls: [ControlMessage] = []
    private(set) var sentInputs: [SurfaceInput] = []
    private(set) var sentBulkFrames: [BulkFrame] = []
    private(set) var flushInboundAudioCount = 0
    var sentFileBytes: Int {
        sentBulkFrames.reduce(0) { sum, frame in
            if case let .chunk(chunk) = frame { sum + chunk.bytes.count } else { sum }
        }
    }

    private let autoGrantCredit: Bool
    private let stopCreditAfterInitial: Bool
    private let suppressFinalConfirmation: Bool
    private var shouldPauseNextInputSend = false
    private var pausedInputGate: CheckedContinuation<Void, Never>?
    private var pausedInputEntered: CheckedContinuation<Void, Never>?
    private var shouldPauseNextClientActivitySend = false
    private var pausedClientActivityGate: CheckedContinuation<Void, Never>?
    private var pausedClientActivityEntered: CheckedContinuation<Void, Never>?
    private var shouldPauseNextAudioFlush = false
    private var pausedAudioFlushGate: CheckedContinuation<Void, Never>?
    private var pausedAudioFlushEntered: CheckedContinuation<Void, Never>?

    init(
        hostInputEnabled: Bool = true,
        autoGrantCredit: Bool = true,
        stopCreditAfterInitial: Bool = false,
        suppressFinalConfirmation: Bool = false
    ) {
        self.hostInputEnabled = hostInputEnabled
        self.autoGrantCredit = autoGrantCredit
        self.stopCreditAfterInitial = stopCreditAfterInitial
        self.suppressFinalConfirmation = suppressFinalConfirmation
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

    func pauseNextInputSend() {
        shouldPauseNextInputSend = true
    }

    func waitUntilInputSendPaused() async {
        if pausedInputGate != nil {
            return
        }
        await withCheckedContinuation { continuation in
            pausedInputEntered = continuation
        }
    }

    func resumePausedInputSend() {
        let gate = pausedInputGate
        pausedInputGate = nil
        gate?.resume()
    }

    func pauseNextClientActivitySend() {
        shouldPauseNextClientActivitySend = true
    }

    func waitUntilClientActivitySendPaused() async {
        if pausedClientActivityGate != nil {
            return
        }
        await withCheckedContinuation { continuation in
            pausedClientActivityEntered = continuation
        }
    }

    func resumePausedClientActivitySend() {
        let gate = pausedClientActivityGate
        pausedClientActivityGate = nil
        gate?.resume()
    }

    func pauseNextAudioFlush() {
        shouldPauseNextAudioFlush = true
    }

    func waitUntilAudioFlushPaused() async {
        if pausedAudioFlushGate != nil {
            return
        }
        await withCheckedContinuation { continuation in
            pausedAudioFlushEntered = continuation
        }
    }

    func resumePausedAudioFlush() {
        let gate = pausedAudioFlushGate
        pausedAudioFlushGate = nil
        gate?.resume()
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if frame.channel == .input, shouldPauseNextInputSend {
            shouldPauseNextInputSend = false
            await withCheckedContinuation { continuation in
                pausedInputGate = continuation
                let waiter = pausedInputEntered
                pausedInputEntered = nil
                waiter?.resume()
            }
        }
        if frame.channel == .control,
           shouldPauseNextClientActivitySend,
           let message = try? ControlMessage.decode(frame.payload),
           case .clientActivity = message {
            shouldPauseNextClientActivitySend = false
            await withCheckedContinuation { continuation in
                pausedClientActivityGate = continuation
                let waiter = pausedClientActivityEntered
                pausedClientActivityEntered = nil
                waiter?.resume()
            }
        }
        if frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) {
            sentControls.append(message)
        } else if frame.channel == .input, let input = try? SurfaceInput.decode(frame.payload) {
            sentInputs.append(input)
        } else if frame.channel == .bulk, let bulk = try? BulkFrame.decode(frame.payload) {
            sentBulkFrames.append(bulk)
            handleAutoCreditIfEnabled(bulk)
        }
    }

    func flushInboundAudio() async {
        if shouldPauseNextAudioFlush {
            shouldPauseNextAudioFlush = false
            await withCheckedContinuation { continuation in
                pausedAudioFlushGate = continuation
                let waiter = pausedAudioFlushEntered
                pausedAudioFlushEntered = nil
                waiter?.resume()
            }
        }
        flushInboundAudioCount += 1
    }

    func deliverInbound(_ frame: WireFrame) {
        if let waiter = receiveWaiter {
            receiveWaiter = nil
            waiter.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func deliverPing(timestampMs: UInt64) throws {
        let ping = ControlMessage.ping(timestampMs: timestampMs)
        try deliverInbound(WireFrame(channel: .control, payload: ping.encode()))
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if isClosed {
            throw .connectionClosed
        }
        if !initialSent {
            initialSent = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 640, height: 360, scaleFactor: 2)
            if let welcome = try? ControlMessage.welcome(
                   WelcomePayload(hostName: "Studio Mac", displays: [display], inputEnabled: hostInputEnabled)
               ).encode(),
               let frame = try? WireFrame(channel: .control, payload: welcome) {
                inboundQueue.append(frame)
            }
        }
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveWaiter = continuation
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        isClosed = true
        receiveWaiter?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveWaiter = nil
    }

    private func handleAutoCreditIfEnabled(_ bulk: BulkFrame) {
        guard autoGrantCredit else {
            return
        }
        switch bulk {
        case let .offer(offer):
            let initial = min(offer.size.value, FileReceiveLedger.creditWindowBytes)
            enqueueStatus(.credit(offer.transferID, creditLimit: initial))
        case let .imageOffer(offer):
            enqueueStatus(.credit(offer.transferID, creditLimit: offer.size.value))
        case let .chunk(chunk):
            guard !stopCreditAfterInitial else {
                return
            }
            if chunk.endOffset >= FileReceiveLedger.creditWindowBytes / 2 {
                enqueueStatus(.credit(
                    chunk.transferID,
                    creditLimit: chunk.endOffset + FileReceiveLedger.creditWindowBytes
                ))
            }
        case let .complete(id):
            if !suppressFinalConfirmation {
                enqueueStatus(.saved(id, savedName: "report.pdf"))
            }
        case .cancel:
            break
        }
    }

    private func enqueueStatus(_ status: FileTransferStatus) {
        if let payload = try? ControlMessage.fileTransfer(status).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            deliverInbound(frame)
        }
    }
}
