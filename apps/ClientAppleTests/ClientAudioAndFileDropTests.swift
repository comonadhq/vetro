import AVFoundation
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroClient

private final class BlockingAudioSessionDouble: AudioSessionControlling, @unchecked Sendable {
    private let state = Mutex<(active: Bool, events: [String])>((false, []))
    private let deactivateEntered = DispatchSemaphore(value: 0)
    private let allowDeactivateFinish = DispatchSemaphore(value: 0)
    private let blockNextDeactivate = Mutex(false)

    func pauseNextDeactivate() {
        blockNextDeactivate.withLock { $0 = true }
    }

    func waitForDeactivateEntry() {
        deactivateEntered.wait()
    }

    func releaseDeactivate() {
        allowDeactivateFinish.signal()
    }

    func snapshot() -> (active: Bool, events: [String]) {
        state.withLock { $0 }
    }

    func activate() throws {
        state.withLock {
            $0.active = true
            $0.events.append("activate")
        }
    }

    func deactivate() {
        let shouldBlock = blockNextDeactivate.withLock { flag -> Bool in
            let current = flag
            flag = false
            return current
        }
        if shouldBlock {
            deactivateEntered.signal()
            allowDeactivateFinish.wait()
        }
        state.withLock {
            $0.active = false
            $0.events.append("deactivate")
        }
    }
}

@Suite("Client Foreground-Only Audio & Credit-Gated File Drop", .serialized)
@MainActor
struct ClientAudioAndFileDropTests {
    @Test("Client bundle declares zero UIBackgroundModes audio [control:client-no-background-audio-mode]")
    func bundleDeclaresNoBackgroundAudioMode() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        #expect(!modes.contains("audio"))

        let bgPolicy = ClientAudioPolicy(
            isAudioEnabled: true,
            isSceneActive: false,
            isPrivacyLocked: false,
            isConnected: true
        )
        #expect(bgPolicy.shouldPlayAudio == false)
        #expect(bgPolicy.effectiveActivity == .background)

        let lockPolicy = ClientAudioPolicy(
            isAudioEnabled: true,
            isSceneActive: true,
            isPrivacyLocked: true,
            isConnected: true
        )
        #expect(lockPolicy.shouldPlayAudio == false)
        #expect(lockPolicy.effectiveActivity == .privacyLocked)
    }

    @Test("AudioToolboxOpusDecoder decodes real 48 kHz stereo Opus packets on iOS")
    func realAudioToolboxOpusDecoderRoundTripOnIOS() throws {
        let pcmFormat = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)
        )
        var opusDesc = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 960,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        let opusFormat = try #require(AVAudioFormat(streamDescription: &opusDesc))
        let encoder = try #require(AVAudioConverter(from: pcmFormat, to: opusFormat))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: 960))
        input.frameLength = 960
        let compressed = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 1, maximumPacketSize: 1276)
        let supply = TestOneShotAudioBuffer(input)
        var encodeError: NSError?
        _ = encoder.convert(to: compressed, error: &encodeError) { _, outStatus in
            guard let next = supply.take() else {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return next
        }
        #expect(encodeError == nil)
        let payload = Data(bytes: compressed.data, count: Int(compressed.byteLength))
        let packet = try AudioFramePacket(
            sequence: 0,
            timestampUs: 0,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: payload
        )

        let decoder = AudioToolboxOpusDecoder()
        let decoded = try decoder.decode(packet)
        #expect((decoded?.frameLength ?? 0) > 0)
    }

    @Test("Client plays audio only in foreground and mutes on background [control:client-audio-foreground-only]")
    func clientAudioForegroundOnlyAndSynchronousMute() async throws {
        let leaseClock = ClientManualClock()
        let decoder = StubAudioDecoder()
        let sink = RecordingAudioSink()
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let store = try await makeConnectedStore(
            transport: transport,
            audioController: ClientAudioController(decoder: decoder, sink: sink),
            audioClock: leaseClock
        )
        defer { Task { await store.disconnect(reason: "test done") } }

        await store.setAudioEnabled(true)
        let audioPacket = try AudioFramePacket(
            sequence: 1,
            timestampUs: 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data([0x01, 0x02, 0x03, 0x04])
        )
        let audioFrame = try WireFrame(channel: .audio, payload: audioPacket.encode())
        await transport.deliverInbound(audioFrame)
        #expect(await waitUntilClientCondition { sink.playedBufferCount == 1 })

        await leaseClock.waitForSleeps(1)
        let foregroundBefore = await transport.sentControls.count { $0 == .clientActivity(.foreground) }
        leaseClock.advance(by: .milliseconds(1600))
        #expect(await waitUntilClientCondition {
            await transport.sentControls.count { $0 == .clientActivity(.foreground) } > foregroundBefore
        })

        let stopCountBefore = sink.stopAndDiscardCount
        let task = store.applyScenePhaseChangeSynchronously(.background)
        #expect(sink.stopAndDiscardCount > stopCountBefore)
        await task?.value
        #expect(await waitUntilClientCondition { await transport.flushInboundAudioCount >= 1 })
        #expect(await waitUntilClientCondition { await transport.sentControls.contains(.clientActivity(.background)) })

        await transport.deliverInbound(audioFrame)
        try await transport.deliverPing(timestampMs: 901)
        #expect(await waitUntilClientCondition { await transport.sentControls.contains(.pong(timestampMs: 901)) })
        #expect(sink.playedBufferCount == 1)
        #expect(store.audioController.discardedPacketCount >= 1)
    }

    @Test("Client file drop streams chunks within credit and completes cleanly")
    func clientFileDropStreamsWithinCredit() async throws {
        let temp = try makeTempUploadFile(name: "report.pdf", byteCount: 192 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }

        let transport = ProductivityTransportDouble(hostInputEnabled: true, autoGrantCredit: true)
        let store = try await makeConnectedStore(transport: transport)
        defer { Task { await store.disconnect(reason: "done") } }

        await store.sendFile(at: temp.fileURL)
        #expect(store.fileTransferProgress == .saved(fileName: "report.pdf"))
        let sentBulks = await transport.sentBulkFrames
        #expect(sentBulks.contains {
            if case .offer = $0 {
                true
            } else {
                false
            }
        })
        #expect(sentBulks.contains {
            if case .complete = $0 {
                true
            } else {
                false
            }
        })
        let totalChunkBytes = sentBulks.reduce(0) { sum, frame in
            if case let .chunk(chunk) = frame {
                return sum + chunk.bytes.count
            }
            return sum
        }
        #expect(totalChunkBytes == temp.payload.count)
    }

    @Test("Client file drop cancels on credit stall timeout [control:client-file-drop-credit-timeout]")
    func clientFileDropCancelsOnCreditTimeout() async throws {
        let temp = try makeTempUploadFile(name: "report.pdf", byteCount: 192 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }

        let creditClock = ClientManualClock()
        let stalledTransport = ProductivityTransportDouble(
            hostInputEnabled: true,
            autoGrantCredit: true,
            stopCreditAfterInitial: true
        )
        let stalledStore = try await makeConnectedStore(
            transport: stalledTransport,
            fileDropClock: creditClock,
            fileDropCreditTimeout: .seconds(5)
        )
        defer { Task { await stalledStore.disconnect(reason: "done") } }

        let sendTask = Task { await stalledStore.sendFile(at: temp.fileURL) }
        #expect(await waitUntilClientCondition {
            let sentInitialWindow = if case let .sending(_, _, sent, _) = stalledStore.fileTransferProgress {
                sent >= FileReceiveLedger.creditWindowBytes
            } else {
                false
            }
            return sentInitialWindow && creditClock.pendingSleeperCount == 1
        })
        creditClock.advance(by: .seconds(6))
        await sendTask.value

        #expect(stalledStore.fileTransferProgress == .failed(fileName: "report.pdf", failure: .creditTimeout))
        let stalledBulks = await stalledTransport.sentBulkFrames
        #expect(stalledBulks.contains {
            if case let .cancel(_, reason) = $0 {
                return reason == .creditTimeout
            }
            return false
        })
    }

    @Test("Client file drop blocks with zero bulk frames in View-Only mode [control:client-file-drop-viewonly-blocked]")
    func clientFileDropBlocksInViewOnlyMode() async throws {
        let temp = try makeTempUploadFile(name: "blocked.txt", byteCount: 5)
        defer { try? FileManager.default.removeItem(at: temp.directory) }

        let transport = ProductivityTransportDouble(hostInputEnabled: false)
        let store = try await makeConnectedStore(transport: transport)
        defer { Task { await store.disconnect(reason: "done") } }

        await store.sendFile(at: temp.fileURL)
        #expect(store.fileTransferProgress == .failed(fileName: "blocked.txt", failure: .viewOnly))
        #expect(await transport.sentBulkFrames.isEmpty)
    }

    @Test("S6: AudioSessionLifecycle orders activation and deactivation so stale stops never mute restarted playback")
    func audioSessionLifecycleOrdersActivationAndDeactivation() throws {
        let session = BlockingAudioSessionDouble()
        let lifecycle = AudioSessionLifecycle(controller: session)

        try lifecycle.activate()
        session.pauseNextDeactivate()
        lifecycle.scheduleDeactivate()
        session.waitForDeactivateEntry()

        let restartDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            try? lifecycle.activate()
            restartDone.signal()
        }
        session.releaseDeactivate()
        restartDone.wait()
        lifecycle.drainForTesting()

        let finalState = session.snapshot()
        #expect(finalState.active == true)
        #expect(finalState.events == ["activate", "deactivate", "activate"])
    }

    @Test("S7: Missing final confirmation after complete reports unconfirmed instead of failure")
    func clientFileDropMissingFinalConfirmationIsUnconfirmedNotFailed() async throws {
        let temp = try makeTempUploadFile(name: "report.pdf", byteCount: 64 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }

        let finalClock = ClientManualClock()
        let transport = ProductivityTransportDouble(
            hostInputEnabled: true,
            autoGrantCredit: true,
            suppressFinalConfirmation: true
        )
        let store = try await makeConnectedStore(
            transport: transport,
            fileDropClock: finalClock,
            fileDropCreditTimeout: .seconds(5)
        )
        defer { Task { await store.disconnect(reason: "done") } }

        let sendTask = Task { await store.sendFile(at: temp.fileURL) }
        #expect(await waitUntilClientCondition {
            let isVerifying = if case .verifying = store.fileTransferProgress {
                true
            } else {
                false
            }
            return isVerifying && finalClock.pendingSleeperCount == 1
        })
        finalClock.advance(by: .seconds(6))
        await sendTask.value

        #expect(store.fileTransferProgress == .unconfirmed(fileName: "report.pdf"))
        #expect(store.fileTransferProgress.isActive == false)
        #expect(store.fileTransferText?.key == "%@ sent to %@. Check Downloads on that Mac.")
        #expect(store.fileTransferText.map { String(localized: $0) }
            == "report.pdf sent to Studio Mac. Check Downloads on that Mac.")
        let sentBulks = await transport.sentBulkFrames
        #expect(!sentBulks.contains {
            if case .cancel = $0 {
                true
            } else {
                false
            }
        })
    }
}

private struct TempUploadFile {
    let directory: URL
    let fileURL: URL
    let payload: Data
}

private extension ClientAudioAndFileDropTests {
    func makeTempUploadFile(name: String, byteCount: Int) throws -> TempUploadFile {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-client-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileURL = tempDir.appendingPathComponent(name)
        let payload = Data((0 ..< byteCount).map { UInt8($0 & 0xFF) })
        try payload.write(to: fileURL)
        return TempUploadFile(directory: tempDir, fileURL: fileURL, payload: payload)
    }

    func makeConnectedStore(
        transport: ProductivityTransportDouble,
        audioController: ClientAudioController = ClientAudioController(
            decoder: StubAudioDecoder(),
            sink: RecordingAudioSink()
        ),
        audioClock: any Clock<Duration> = ContinuousClock(),
        fileDropClock: any Clock<Duration> = ContinuousClock(),
        fileDropCreditTimeout: Duration = .seconds(15)
    ) async throws -> WorkspaceStore {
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
            transportFactory: { _ in transport },
            audioController: audioController,
            productivityConfig: ClientProductivityConfiguration(
                audioLeaseInterval: .milliseconds(1500),
                audioClock: audioClock,
                fileDropCreditTimeout: fileDropCreditTimeout,
                fileDropClock: fileDropClock
            )
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(await waitUntilClientCondition { store.connectionState.isConnected })
        return store
    }

    func waitUntilClientCondition(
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
