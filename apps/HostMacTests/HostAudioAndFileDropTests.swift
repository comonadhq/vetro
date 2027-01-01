import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

private actor HostTestAudioSource: SystemAudioSource {
    private var onPCM: (@Sendable (CapturedAudioPCM) -> Void)?
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start(onPCM: @escaping @Sendable (CapturedAudioPCM) -> Void) async throws(CaptureError) {
        startCount += 1
        isRunning = true
        self.onPCM = onPCM
    }

    func stop() async {
        stopCount += 1
        isRunning = false
        onPCM = nil
    }

    func emitSample(timestampUs: UInt64 = 20000) throws {
        let samples = [Float32](repeating: 0.1, count: 960 * 2)
        let data = samples.withUnsafeBytes { Data($0) }
        let pcm = try CapturedAudioPCM(interleavedFloat32: data, timestampUs: timestampUs)
        onPCM?(pcm)
    }
}

private struct HostProductivityFixture {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let audioSource: HostTestAudioSource
    let leaseClock: HostManualClock
    let downloadsDir: URL
    let controller: HostSessionController
    let client: ClientQuicTransport

    @MainActor
    func tearDown() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: downloadsDir)
    }
}

@Suite("Host Audio Streaming & Session-Bound File Drop", .serialized)
@MainActor
struct HostAudioAndFileDropTests {
    @Test("Host streams Opus in foreground and stops on lease expiry [control:host-audio-foreground-lease]")
    func hostAudioForegroundLeaseAndStopOnDroppedFrame() async throws {
        let fixture = try await makeConnectedProductivityFixture()
        defer { Task { await fixture.tearDown() } }

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setAudioEnabled(true), on: fixture.client)
        let streamingState = try await receiveControlMatching(on: fixture.client) { message in
            if case let .audioState(state) = message {
                return state
            }
            return nil
        }
        #expect(streamingState == .streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2))
        #expect(await fixture.audioSource.isRunning == true)

        try await fixture.audioSource.emitSample(timestampUs: 20000)
        let audioFrame = try await receiveFrameMatching(on: fixture.client) { $0.channel == .audio }
        let audioPacket = try AudioFramePacket.decode(audioFrame.payload)
        #expect(audioPacket.codec == .opus && audioPacket.sampleRateHz == 48000 && audioPacket.channelCount == 2)

        try await sendControl(.clientActivity(.privacyLocked), on: fixture.client)
        let lockedSilent = try await receiveControlMatching(on: fixture.client) { message in
            if case let .audioState(state) = message {
                return state
            }
            return nil
        }
        #expect(lockedSilent == .silent(.clientInactive))
        #expect(await fixture.audioSource.isRunning == false)

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        let resumed = try await receiveControlMatching(on: fixture.client) { message in
            if case let .audioState(state) = message {
                return state
            }
            return nil
        }
        #expect(resumed == .streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2))

        await fixture.leaseClock.waitForSleeps(2)
        fixture.leaseClock.advance(by: .seconds(5))

        let expiredSilent = try await receiveControlMatching(on: fixture.client) { message in
            if case let .audioState(state) = message {
                return state
            }
            return nil
        }
        #expect(expiredSilent == .silent(.clientInactive))
        #expect(await fixture.audioSource.isRunning == false)
    }

    @Test("Host verifies SHA-256 and commits exclusively without overwrite [control:host-file-drop-verified-commit]")
    func hostFileDropCreditVerifiedExclusiveCommitAndIntegrityReject() async throws {
        let fixture = try await makeConnectedProductivityFixture()
        defer { Task { await fixture.tearDown() } }

        let payload = Data((0 ..< (192 * 1024)).map { UInt8($0 & 0xFF) })
        let savedFirst = try await uploadFile(
            name: "report.pdf",
            bytes: payload,
            digestOverride: nil,
            on: fixture.client
        )
        #expect(savedFirst == .saved(savedFirst.transferID, savedName: "report.pdf"))
        let firstURL = fixture.downloadsDir.appendingPathComponent("report.pdf")
        #expect(try Data(contentsOf: firstURL) == payload)
        #expect(stagingFiles(in: fixture.downloadsDir).isEmpty)

        let payload2 = Data(repeating: 0x5A, count: 4096)
        let savedSecond = try await uploadFile(
            name: "report.pdf",
            bytes: payload2,
            digestOverride: nil,
            on: fixture.client
        )
        #expect(savedSecond == .saved(savedSecond.transferID, savedName: "report (1).pdf"))
        #expect(try Data(contentsOf: firstURL) == payload)
        #expect(try Data(contentsOf: fixture.downloadsDir.appendingPathComponent("report (1).pdf")) == payload2)
        #expect(stagingFiles(in: fixture.downloadsDir).isEmpty)

        let badDigest = try FileSHA256Digest(Data(repeating: 0x00, count: 32))
        let badResult = try await uploadFile(
            name: "corrupt.bin",
            bytes: Data(repeating: 0x42, count: 2048),
            digestOverride: badDigest,
            on: fixture.client
        )
        #expect(badResult == .failed(badResult.transferID, .integrity))
        #expect(!FileManager.default
            .fileExists(atPath: fixture.downloadsDir.appendingPathComponent("corrupt.bin").path))
        #expect(stagingFiles(in: fixture.downloadsDir).isEmpty)
    }

    @Test("Host halts credit and deletes partials on revoke or view-only [control:host-file-drop-revocation-cleanup]")
    func hostFileDropRevocationAndViewOnlyCleanup() async throws {
        let fixture = try await makeConnectedProductivityFixture()
        defer { Task { await fixture.tearDown() } }

        let firstID = FileTransferID(UUID())
        let body = Data(repeating: 0x77, count: 32768)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let offer1 = try FileOffer(
            transferID: firstID,
            name: TransferBasename("draft.txt"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await sendBulk(.offer(offer1), on: fixture.client)
        let credit1 = try await receiveFileStatus(for: firstID, on: fixture.client)
        #expect(credit1 == .credit(firstID, creditLimit: 32768))
        try await sendBulk(
            .chunk(FileChunk(transferID: firstID, offset: 0, bytes: Data(body.prefix(16384)))),
            on: fixture.client
        )

        let staged = await waitUntilHostCondition { !stagingFiles(in: fixture.downloadsDir).isEmpty }
        #expect(staged)

        await fixture.controller.setViewOnly(true)
        let viewOnlyFailure = try await receiveFileStatus(for: firstID, on: fixture.client)
        #expect(viewOnlyFailure == .failed(firstID, .viewOnly))
        #expect(stagingFiles(in: fixture.downloadsDir).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.downloadsDir.appendingPathComponent("draft.txt").path))

        await fixture.controller.setViewOnly(false)
        let secondID = FileTransferID(UUID())
        let offer2 = try FileOffer(
            transferID: secondID,
            name: TransferBasename("aborted.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await sendBulk(.offer(offer2), on: fixture.client)
        _ = try await receiveFileStatus(for: secondID, on: fixture.client)
        try await sendBulk(
            .chunk(FileChunk(transferID: secondID, offset: 0, bytes: Data(body.prefix(16384)))),
            on: fixture.client
        )
        #expect(await waitUntilHostCondition { !stagingFiles(in: fixture.downloadsDir).isEmpty })

        await fixture.client.close()
        let cleaned = await waitUntilHostCondition { stagingFiles(in: fixture.downloadsDir).isEmpty }
        #expect(cleaned)
        #expect(!FileManager.default
            .fileExists(atPath: fixture.downloadsDir.appendingPathComponent("aborted.bin").path))
    }

    @Test("Host peer revocation mid-transfer deletes staging partial and writes nothing to Downloads")
    func hostFileDropPeerRevocationDeletesPartial() async throws {
        let fixture = try await makeConnectedProductivityFixture()
        defer { Task { await fixture.tearDown() } }

        let transferID = FileTransferID(UUID())
        let body = Data(repeating: 0x33, count: 32768)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("revoked.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await sendBulk(.offer(offer), on: fixture.client)
        _ = try await receiveFileStatus(for: transferID, on: fixture.client)
        try await sendBulk(
            .chunk(FileChunk(transferID: transferID, offset: 0, bytes: Data(body.prefix(16384)))),
            on: fixture.client
        )
        #expect(await waitUntilHostCondition { !stagingFiles(in: fixture.downloadsDir).isEmpty })

        let peer = try #require(fixture.controller.pairedPeers.first)
        try await fixture.controller.revokePeer(peer)
        let cleaned = await waitUntilHostCondition { stagingFiles(in: fixture.downloadsDir).isEmpty }
        #expect(cleaned)
        #expect(!FileManager.default
            .fileExists(atPath: fixture.downloadsDir.appendingPathComponent("revoked.bin").path))
    }
}

private extension HostAudioAndFileDropTests {
    func makeConnectedProductivityFixture() async throws -> HostProductivityFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let audioSource = HostTestAudioSource()
        let leaseClock = HostManualClock()
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-filedrop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            audioSource: audioSource,
            audioForegroundLeaseDuration: .seconds(4),
            audioLeaseClock: leaseClock,
            downloadsStaging: LocalDownloadsStaging(downloadsDirectory: downloadsDir, availableBytes: { _ in nil }),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await sendControl(
            .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)),
            on: client
        )
        _ = try await receiveControlMatching(on: client) { message in
            if case .welcome = message {
                return true
            }
            return nil
        }
        try await showFirstPicture(on: controller)
        return HostProductivityFixture(
            hostKey: hostKey,
            clientKey: clientKey,
            audioSource: audioSource,
            leaseClock: leaseClock,
            downloadsDir: downloadsDir,
            controller: controller,
            client: client
        )
    }

    func uploadFile(
        name: String,
        bytes: Data,
        digestOverride: FileSHA256Digest?,
        on client: ClientQuicTransport
    ) async throws -> FileTransferStatus {
        let id = FileTransferID(UUID())
        let digest = try digestOverride ?? FileSHA256Digest(Data(SHA256.hash(data: bytes)))
        let offer = try FileOffer(
            transferID: id,
            name: TransferBasename(name),
            size: FileByteCount(UInt64(bytes.count)),
            digest: digest
        )
        try await sendBulk(.offer(offer), on: client)
        var creditLimit: UInt64 = 0
        var offset: UInt64 = 0
        while offset < UInt64(bytes.count) {
            while creditLimit <= offset {
                let status = try await receiveFileStatus(for: id, on: client)
                switch status {
                case let .credit(_, limit):
                    creditLimit = max(creditLimit, limit)
                case .saved, .failed, .needsSpace:
                    return status
                }
            }
            let remaining = Int(min(UInt64(FileChunk.maxBytes), min(creditLimit, UInt64(bytes.count)) - offset))
            let start = Int(offset)
            let chunkBytes = bytes.subdata(in: start ..< (start + remaining))
            try await sendBulk(.chunk(FileChunk(transferID: id, offset: offset, bytes: chunkBytes)), on: client)
            offset += UInt64(remaining)
        }
        try await sendBulk(.complete(id), on: client)
        while true {
            let status = try await receiveFileStatus(for: id, on: client)
            if case .credit = status {
                continue
            }
            return status
        }
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func sendBulk(_ frame: BulkFrame, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .bulk, payload: frame.encode()))
    }

    func receiveFileStatus(
        for id: FileTransferID,
        on client: ClientQuicTransport
    ) async throws -> FileTransferStatus {
        try await receiveControlMatching(on: client) { message in
            guard case let .fileTransfer(status) = message, status.transferID == id else {
                return nil
            }
            return status
        }
    }

    func receiveControlMatching<T>(
        on client: ClientQuicTransport,
        matcher: (ControlMessage) -> T?
    ) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               let value = matcher(message) {
                return value
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }

    func receiveFrameMatching(
        on client: ClientQuicTransport,
        predicate: (WireFrame) -> Bool
    ) async throws -> WireFrame {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            let frame = try await client.receiveFrame()
            if predicate(frame) {
                return frame
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }

    func stagingFiles(in downloadsDir: URL) -> [String] {
        let stagingDir = downloadsDir.appendingPathComponent(".vetro-staging", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(atPath: stagingDir.path)) ?? []
    }

    func waitUntilHostCondition(
        timeout: Duration = .seconds(3),
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }
}

private extension FileTransferStatus {
    var transferID: FileTransferID {
        switch self {
        case let .credit(id, _), let .saved(id, _), let .failed(id, _), let .needsSpace(id, _):
            id
        }
    }
}

extension HostProductivityHardeningTests {
    @Test("S18: Bulk dispatch queue overflow aborts current transfer and preserves interactive writes")
    func bulkQueueOverflowPreservesSessionGrantForLaterOffers() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let sessionID = try #require(rig.controller.activeSessionID)
        let arbiter = try #require(rig.controller.sessionArbiter)
        let firstOffer = try makeHardeningOffer(name: "overflowed.bin", body: Data(repeating: 0x31, count: 4096))
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(firstOffer).encode()))
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(firstOffer.transferID, creditLimit: 4096))
        })

        let flood = BulkFrame.cancel(FileTransferID(UUID()), .cancelledByClient)
        for _ in 0 ..< 17 {
            await rig.controller.handleIncomingBulkFrame(flood, sessionID: sessionID, on: arbiter)
        }
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.failed(firstOffer.transferID, .protocolViolation))
        })

        let secondBody = Data(repeating: 0x32, count: 4096)
        let secondOffer = try makeHardeningOffer(name: "after-overflow.bin", body: secondBody)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(secondOffer).encode()))
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(secondOffer.transferID, creditLimit: 4096))
        })
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: secondOffer.transferID, offset: 0, bytes: secondBody))
                .encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.complete(secondOffer.transferID).encode()
        ))
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.saved(secondOffer.transferID, savedName: "after-overflow.bin"))
        })
    }

    @Test("S18: Revoked commit keeps attempt until revoke reports failure and clears ledger")
    func revokedCommitKeepsAttemptUntilRevokeReportsFailure() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vetro-s18-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let statuses = Mutex<[FileTransferStatus]>([])
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: dir, revokeBeforeCommit: true)
        let receiver = HostFileReceiver(staging: staging) { status, _ in
            statuses.withLock { $0.append(status) }
        }
        let sid = UUID()
        let auth: FileWriteAuthority = .interactive(sessionID: sid)
        let gate = CommitAuthorityGate()
        let body = Data(repeating: 0x39, count: 2048)
        let offer = try makeHardeningOffer(name: "revoked-commit.bin", body: body)
        let id = offer.transferID
        await receiver.receive(.offer(offer), sessionID: sid, authority: auth, commitGate: gate)
        let chunk = try BulkFrame.chunk(FileChunk(transferID: id, offset: 0, bytes: body))
        await receiver.receive(chunk, sessionID: sid, authority: auth, commitGate: gate)
        await receiver.receive(.complete(id), sessionID: sid, authority: auth, commitGate: gate)
        #expect(gate.isRevoked)
        await receiver.revoke(sessionID: sid, failure: .protocolViolation, notifyClient: true, expectedGate: gate)
        #expect(statuses.withLock { $0 }.contains(.failed(id, .protocolViolation)))

        let nextOffer = try makeHardeningOffer(name: "next-after-revoke.bin", body: body)
        let nextGate = CommitAuthorityGate()
        await receiver.receive(.offer(nextOffer), sessionID: sid, authority: auth, commitGate: nextGate)
        #expect(statuses.withLock { $0 }.contains(.credit(nextOffer.transferID, creditLimit: 2048)))
        await receiver.revoke(sessionID: sid, failure: .cancelledByClient, notifyClient: false, expectedGate: nextGate)
    }
}
