import AVFoundation
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroClient

@MainActor
private final class RecordingPlayerNodeDouble: AudioPlayerNodeControlling {
    private(set) var isPlaying = false
    private(set) var pendingCompletions: [@Sendable () -> Void] = []
    private(set) var peakPendingBuffers = 0
    private(set) var stopAndResetCount = 0

    func scheduleBuffer(_: AVAudioPCMBuffer, onComplete: @escaping @Sendable () -> Void) {
        pendingCompletions.append(onComplete)
        peakPendingBuffers = max(peakPendingBuffers, pendingCompletions.count)
    }

    func play() {
        isPlaying = true
    }

    func stopAndReset() {
        isPlaying = false
        stopAndResetCount += 1
        let flushed = pendingCompletions
        pendingCompletions.removeAll()
        for completion in flushed {
            completion()
        }
    }

    func finishOldestBuffer() {
        guard !pendingCompletions.isEmpty else {
            return
        }
        let completion = pendingCompletions.removeFirst()
        completion()
    }
}

private final class NoOpAudioSessionController: AudioSessionControlling, Sendable {
    func activate() throws {}
    func deactivate() {}
}

@Suite("Client Productivity Hardening", .serialized)
@MainActor
struct ClientProductivityHardeningTests {
    @Test(
        "Audio and file transfer survive a disconnect during welcome [control:client-welcome-failover]",
        .timeLimit(.minutes(1))
    )
    func failoverPreservesNegotiatedWelcomeForProductivityControls() async throws {
        let transport1 = ProductivityTransportDouble(hostInputEnabled: true)
        let transport2 = ProductivityTransportDouble(hostInputEnabled: true)
        await transport1.pauseNextClientActivitySend()
        let store = try await makeFailoverStore(transports: [transport1, transport2])
        defer { Task { await store.disconnect(reason: "done") } }

        await transport1.waitUntilClientActivitySendPaused()
        await transport1.close()
        await transport1.resumePausedClientActivitySend()
        #expect(await waitCondition {
            let sentOnNewRoute = await !transport2.sentControls.isEmpty
            return store.connectionState.isConnected && store.failoverStatus == .idle && sentOnNewRoute
        })

        let expectedAudioState = AudioStreamState.streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2)
        let audioStateFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.audioState(expectedAudioState).encode()
        )
        await transport2.deliverInbound(audioStateFrame)
        #expect(await waitCondition { store.hostAudioState == expectedAudioState })

        let temp = try makeUploadFile(name: "report.pdf", byteCount: 32 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        await store.sendFile(at: temp.fileURL)
        #expect(store.fileTransferProgress == .saved(fileName: "report.pdf"))
        #expect(store.connectionState.isConnected)
    }

    @Test("A cancel that comes before the offer goes out again after it [control:client-file-early-cancel]")
    func earlyCancelFollowsTheOffer() async throws {
        let temp = try makeUploadFile(name: "early.bin", byteCount: 10)
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        let sender = ClientFileDropSender()
        let sent = Mutex<[BulkFrame]>([])
        let last = Mutex(ClientFileTransferProgress.idle)
        await sender.sendFile(
            at: temp.fileURL,
            over: .sample,
            sendBulk: { frame in
                if case .offer = frame {
                    await sender.cancel(failure: .cancelledByClient) { early in sent.withLock { $0.append(early) } }
                }
                sent.withLock { $0.append(frame) }
            },
            onProgress: { progress in last.withLock { $0 = progress } }
        )
        let frames = sent.withLock(\.self)
        guard case let .offer(offer) = frames.dropFirst().first else {
            Issue.record("Expected the offer after the early cancel, got \(frames)")
            return
        }
        #expect(frames.last == .cancel(offer.transferID, .cancelledByClient))
        #expect(frames.count == 3)
        #expect(last.withLock(\.self) == .failed(fileName: "early.bin", failure: .cancelledByClient))
    }

    @Test("A cancel at the start or at the end stops the file [control:client-file-cancel-window]", arguments: [
        "start", "end"
    ])
    func cancelInEachWindow(step: String) async throws {
        let temp = try makeUploadFile(name: "window.bin", byteCount: 10)
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        let sender = ClientFileDropSender()
        let sent = Mutex<[BulkFrame]>([])
        let last = Mutex(ClientFileTransferProgress.idle)
        await sender.sendFile(
            at: temp.fileURL,
            over: .sample,
            sendBulk: { frame in
                sent.withLock { $0.append(frame) }
                if case let .offer(offer) = frame {
                    await sender.receiveStatus(.credit(offer.transferID, creditLimit: offer.size.value))
                }
            },
            onProgress: { progress in
                last.withLock { $0 = progress }
                switch (progress, step) {
                case (.preparing, "start"), (.verifying, "end"):
                    await sender.cancel(failure: .cancelledByClient, sendBulk: nil)
                default:
                    break
                }
            }
        )
        #expect(sent.withLock(\.count) == (step == "start" ? 0 : 2))
        #expect(last.withLock(\.self) == .failed(fileName: "window.bin", failure: .cancelledByClient))
    }

    @Test("S14: Cancelling during final sending progress update prevents complete frame from being sent")
    func cancelDuringFinalProgressUpdateDoesNotSendComplete() async throws {
        let temp = try makeUploadFile(name: "cancel-race.bin", byteCount: 16 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }

        let sender = ClientFileDropSender()
        let sentFrames = Mutex<[BulkFrame]>([])
        let sendBulk: ClientFileDropSender.BulkSender = { frame in
            sentFrames.withLock { $0.append(frame) }
            if case let .offer(offer) = frame {
                Task {
                    await sender.receiveStatus(.credit(offer.transferID, creditLimit: offer.size.value))
                }
            }
        }
        let finalProgress = Mutex<ClientFileTransferProgress>(.idle)
        await sender.sendFile(
            at: temp.fileURL,
            over: .sample,
            sendBulk: sendBulk,
            onProgress: { progress in
                finalProgress.withLock { $0 = progress }
                if case let .sending(sending) = progress, sending.sentBytes == sending.totalBytes {
                    await sender.cancel(failure: .cancelledByClient, sendBulk: sendBulk)
                }
            }
        )

        let recordedFrames = sentFrames.withLock { $0 }
        #expect(!recordedFrames.contains {
            if case .complete = $0 {
                true
            } else {
                false
            }
        })
        #expect(finalProgress.withLock { $0 } == .failed(fileName: "cancel-race.bin", failure: .cancelledByClient))
        let id = FileTransferID(UUID())
        let sending = ClientFileSending(transferID: id, fileName: "a", sentBytes: 1, totalBytes: 2, speed: nil)
        #expect(ClientFileTransferProgress.sending(sending).canCancel)
        #expect(!ClientFileTransferProgress.verifying(transferID: id, fileName: "a").canCancel)
    }

    @Test("S15: AVAudioEngineOutputSink caps pending playback buffers and discards stale bursts")
    func audioOutputSinkCapsPendingBuffersAndDiscardsStaleBursts() throws {
        let playerNode = RecordingPlayerNodeDouble()
        let lifecycle = AudioSessionLifecycle(controller: NoOpAudioSessionController())
        let sink = AVAudioEngineOutputSink(sessionLifecycle: lifecycle, playerNode: playerNode)
        let format = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)
        )

        for _ in 0 ..< AVAudioEngineOutputSink.defaultMaxPendingBuffers {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
            buffer.frameLength = 960
            sink.play(buffer)
        }
        playerNode.finishOldestBuffer()
        let steadyBuffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
        steadyBuffer.frameLength = 960
        sink.play(steadyBuffer)
        #expect(playerNode.stopAndResetCount == 0)

        for _ in 0 ..< 10 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
            buffer.frameLength = 960
            sink.play(buffer)
        }

        #expect(playerNode.peakPendingBuffers <= AVAudioEngineOutputSink.defaultMaxPendingBuffers)
        #expect(playerNode.pendingCompletions.count <= AVAudioEngineOutputSink.defaultMaxPendingBuffers)
        #expect(playerNode.stopAndResetCount >= 1)
        #expect(playerNode.isPlaying)
    }

    private func makeFailoverStore(transports: [ProductivityTransportDouble]) async throws -> WorkspaceStore {
        let nextIndex = Mutex(0)
        let keychain = InMemoryClientKeychainBackend()
        let hostKey = NoisePrivateKey()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:7443"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current in
                    let value = min(current, transports.count - 1)
                    current += 1
                    return value
                }
                return transports[index]
            },
            connectionCheckProber: { _, _, _, _ in 5 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 2,
                baseBackoffSeconds: 0,
                maxBackoffSeconds: 0,
                staggerDelay: .milliseconds(1),
                sleeper: { _ in }
            )
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(await waitCondition { store.connectionState.isConnected })
        return store
    }

    private func makeUploadFile(name: String, byteCount: Int) throws -> (directory: URL, fileURL: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vetro-s5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(name)
        try Data((0 ..< byteCount).map { UInt8($0 & 0xFF) }).write(to: fileURL)
        return (dir, fileURL)
    }

    private func waitCondition(
        timeout: Duration = .seconds(3),
        condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}
