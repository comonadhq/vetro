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

actor HardeningStubAudioSource: SystemAudioSource {
    private(set) var isRunning = false
    private let stopGate: StagingPauseGate?

    init(stopGate: StagingPauseGate? = nil) {
        self.stopGate = stopGate
    }

    func start(
        onPCM _: @escaping @Sendable (CapturedAudioPCM) -> Void
    ) async throws(CaptureError) {
        isRunning = true
    }

    func stop() async {
        if let stopGate {
            await stopGate.enterAndWait()
        }
        isRunning = false
    }
}

actor StagingPauseGate {
    private var paused = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        paused = true
        let waiter = enteredWaiter
        enteredWaiter = nil
        waiter?.resume()
        await withCheckedContinuation { continuation in
            if paused {
                releaseWaiters.append(continuation)
            } else {
                continuation.resume()
            }
        }
    }

    func waitUntilEntered() async {
        if paused {
            return
        }
        await withCheckedContinuation { continuation in
            if paused {
                continuation.resume()
            } else {
                enteredWaiter = continuation
            }
        }
    }

    func release() {
        paused = false
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}

actor GatedCommitDownloadsStaging: DownloadsStaging {
    private let inner: LocalDownloadsStaging
    private let commitGate: StagingPauseGate?
    private let postCommitGate: StagingPauseGate?
    private let discardGate: StagingPauseGate?
    private let revokeBeforeCommit: Bool

    init(
        downloadsDirectory: URL,
        gate: StagingPauseGate? = nil,
        postCommitGate: StagingPauseGate? = nil,
        discardGate: StagingPauseGate? = nil,
        revokeBeforeCommit: Bool = false
    ) {
        inner = LocalDownloadsStaging(downloadsDirectory: downloadsDirectory, availableBytes: { _ in nil })
        commitGate = gate
        self.postCommitGate = postCommitGate
        self.discardGate = discardGate
        self.revokeBeforeCommit = revokeBeforeCommit
    }

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        try await inner.openStaging(for: offer, sessionID: sessionID)
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        try await inner.append(bytes, to: staging)
    }

    func commitExclusive(
        attemptToken: UUID,
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        if let commitGate {
            await commitGate.enterAndWait()
        }
        if revokeBeforeCommit {
            authorityGate.markRevokedSynchronously()
        }
        let result = await inner.commitExclusive(
            attemptToken: attemptToken,
            staging: staging,
            name: name,
            authorityGate: authorityGate
        )
        if let postCommitGate {
            await postCommitGate.enterAndWait()
        }
        return result
    }

    func discard(staging: URL) async {
        if let discardGate {
            await discardGate.enterAndWait()
        }
        await inner.discard(staging: staging)
    }
}

@MainActor
struct HardeningSessionRig {
    let controller: HostSessionController
    let client: ClientQuicTransport
    let injector: StubHIDInjector
    let audioSource: HardeningStubAudioSource
    let downloadsDir: URL
    let commitGate: StagingPauseGate?
    let discardGate: StagingPauseGate?
    let audioStopGate: StagingPauseGate?

    func tearDown() async {
        await commitGate?.release()
        await discardGate?.release()
        await audioStopGate?.release()
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: downloadsDir)
    }
}

@Suite("Host Productivity Hardening (Sol 6.2 S1/S2/S3/S5/S8)", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostProductivityHardeningTests {
    @Test("S1: Turning on View-Only during commit fsync blocks link into Downloads")
    func viewOnlyDuringCommitBlocksLinkIntoDownloads() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-s1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let gate = StagingPauseGate()
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: downloadsDir, gate: gate)
        let statuses = Mutex<[FileTransferStatus]>([])
        let receiver = HostFileReceiver(staging: staging) { status, _ in
            statuses.withLock { $0.append(status) }
        }

        let sessionID = UUID()
        let body = Data(repeating: 0xAB, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let offer = try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("secret.txt"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )

        await receiver.receive(.offer(offer), sessionID: sessionID, authority: .interactive(sessionID: sessionID))
        try await receiver.receive(
            .chunk(FileChunk(transferID: offer.transferID, offset: 0, bytes: body)),
            sessionID: sessionID,
            authority: .interactive(sessionID: sessionID)
        )

        let completeTask = Task {
            await receiver.receive(
                .complete(offer.transferID),
                sessionID: sessionID,
                authority: .interactive(sessionID: sessionID)
            )
        }
        await gate.waitUntilEntered()
        await receiver.revoke(sessionID: sessionID, failure: .viewOnly, notifyClient: true)
        await gate.release()
        await completeTask.value

        let destURL = downloadsDir.appendingPathComponent("secret.txt")
        #expect(!FileManager.default.fileExists(atPath: destURL.path))
        let stagingDir = downloadsDir.appendingPathComponent(".vetro-staging", isDirectory: true)
        let leftover = (try? FileManager.default.contentsOfDirectory(atPath: stagingDir.path)) ?? []
        #expect(leftover.isEmpty)
    }

    @Test("S2: Stalled file commit fsync does not block Host app control handler")
    func stalledBulkCommitDoesNotBlockHostControlHandler() async throws {
        let gate = StagingPauseGate()
        let rig = try await makeHardeningRig(commitGate: gate, negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let body = Data(repeating: 0x44, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let transferID = FileTransferID(UUID())
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("slow.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            if case let .fileTransfer(.credit(id, _)) = $0 {
                id == transferID
            } else {
                false
            }
        }
        try await rig.client.sendFrame(
            WireFrame(
                channel: .bulk,
                payload: BulkFrame.chunk(FileChunk(transferID: transferID, offset: 0, bytes: body)).encode()
            )
        )
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(transferID).encode()))
        await gate.waitUntilEntered()

        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.clientActivity(.foreground).encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setAudioEnabled(true).encode()
        ))
        let audioStateReply = try await awaitControl(on: rig.client, timeout: .seconds(1)) {
            if case .audioState(.streaming) = $0 {
                true
            } else {
                false
            }
        }
        #expect(audioStateReply)
        await gate.release()
    }

    @Test("S8: Enabling View-Only releases held keys before waiting on file commit cleanup")
    func viewOnlyReleasesHeldKeysBeforeFileCleanup() async throws {
        let discardGate = StagingPauseGate()
        let rig = try await makeHardeningRig(discardGate: discardGate, negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let sessionID = try #require(rig.controller.activeSessionID)
        try await rig.controller.inputEngine.handleInput(
            .key(scancode: 0, isDown: true, modifiers: []),
            sessionID: sessionID,
            sessionPhase: .active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        )
        #expect(rig.injector.recordedActions().contains(.key(scancode: 0, isDown: true, modifiers: [])))

        let body = Data(repeating: 0x22, count: 32768)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let transferID = FileTransferID(UUID())
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("held.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            if case let .fileTransfer(.credit(id, _)) = $0 {
                id == transferID
            } else {
                false
            }
        }
        try await rig.client.sendFrame(
            WireFrame(
                channel: .bulk,
                payload: BulkFrame.chunk(FileChunk(transferID: transferID, offset: 0, bytes: Data(body.prefix(16384))))
                    .encode()
            )
        )
        let staged = await waitUntilTrue(timeout: .seconds(2)) {
            let dir = rig.downloadsDir.appendingPathComponent(".vetro-staging", isDirectory: true)
            return !((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty
        }
        #expect(staged)

        let viewOnlyTask = Task {
            await rig.controller.setViewOnly(true)
        }
        await discardGate.waitUntilEntered()
        let releasedBeforeDiscardFinishes = await waitUntilTrue(timeout: .seconds(2)) {
            rig.injector.recordedActions().contains(.key(scancode: 0, isDown: false, modifiers: []))
        }
        #expect(releasedBeforeDiscardFinishes)

        await discardGate.release()
        await viewOnlyTask.value
        #expect(!FileManager.default.fileExists(atPath: rig.downloadsDir.appendingPathComponent("held.bin").path))
    }

    @Test("S3: Delayed setAudioEnabled(true) after mute cannot start capture without a live foreground lease")
    func muteThenEnableWithoutForegroundLeaseCannotStream() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.clientActivity(.foreground).encode())
        )
        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(true).encode())
        )
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            if case .audioState(.streaming) = $0 {
                true
            } else {
                false
            }
        })

        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(false).encode())
        )
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            if case .audioState(.silent(.notRequested)) = $0 {
                true
            } else {
                false
            }
        })

        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(true).encode())
        )
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            if case .audioState(.silent(.clientInactive)) = $0 {
                true
            } else {
                false
            }
        })
        #expect(await rig.audioSource.isRunning == false)
    }

    @Test("S5: Host rejects pre-hello audio capture requests before v7 negotiation")
    func preHelloAudioCannotStartCapture() async throws {
        let rig = try await makeHardeningRig(negotiateHello: false)
        defer { Task { await rig.tearDown() } }
        try await waitUntilMain { rig.controller.activeSessionID != nil }

        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.clientActivity(.foreground).encode())
        )
        try await rig.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(true).encode())
        )
        try await waitUntilMain { rig.controller.activeSessionID == nil }
        #expect(await rig.audioSource.isRunning == false)
        #expect(rig.controller.audioStreamState == .silent(.notRequested))
    }
}

extension HostProductivityHardeningTests {
    func makeHardeningRig(
        commitGate: StagingPauseGate? = nil,
        discardGate: StagingPauseGate? = nil,
        audioStopGate: StagingPauseGate? = nil,
        negotiateHello: Bool
    ) async throws -> HardeningSessionRig {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-hardening-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let staging = GatedCommitDownloadsStaging(
            downloadsDirectory: downloadsDir,
            gate: commitGate,
            discardGate: discardGate
        )
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let injector = StubHIDInjector()
        let audioSource = HardeningStubAudioSource(stopGate: audioStopGate)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            audioSource: audioSource,
            audioForegroundLeaseDuration: .seconds(4),
            downloadsStaging: staging,
            encoderFactory: instantEncoder,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        if negotiateHello {
            try await negotiateV7Hello(on: client)
            try await showFirstPicture(on: controller)
        }
        return HardeningSessionRig(
            controller: controller,
            client: client,
            injector: injector,
            audioSource: audioSource,
            downloadsDir: downloadsDir,
            commitGate: commitGate,
            discardGate: discardGate,
            audioStopGate: audioStopGate
        )
    }

    func negotiateV7Hello(on client: ClientQuicTransport) async throws {
        let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
        try await client.sendFrame(WireFrame(channel: .control, payload: hello.encode()))
        _ = try await awaitControl(on: client, timeout: .seconds(2)) {
            if case .welcome = $0 {
                true
            } else {
                false
            }
        }
    }

    func waitUntilTrue(
        timeout: Duration,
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

    func awaitControl(
        on client: ClientQuicTransport,
        timeout: Duration,
        predicate: @escaping @Sendable (ControlMessage) -> Bool
    ) async throws -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    guard let frame = try? await client.receiveFrame() else {
                        return false
                    }
                    if frame.channel == .control,
                       let message = try? ControlMessage.decode(frame.payload),
                       predicate(message) {
                        return true
                    }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}
