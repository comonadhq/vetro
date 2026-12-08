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

private actor HardeningStubAudioSource: SystemAudioSource {
    private(set) var isRunning = false

    func start(
        onPCM _: @escaping @Sendable (CapturedAudioPCM) -> Void
    ) async throws(CaptureError) {
        isRunning = true
    }

    func stop() async {
        isRunning = false
    }
}

private actor StagingPauseGate {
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

private actor GatedCommitDownloadsStaging: DownloadsStaging {
    private let inner: LocalDownloadsStaging
    private let commitGate: StagingPauseGate?
    private let discardGate: StagingPauseGate?

    init(
        downloadsDirectory: URL,
        gate: StagingPauseGate? = nil,
        discardGate: StagingPauseGate? = nil
    ) {
        inner = LocalDownloadsStaging(downloadsDirectory: downloadsDirectory)
        commitGate = gate
        self.discardGate = discardGate
    }

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        try await inner.openStaging(for: offer, sessionID: sessionID)
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        try await inner.append(bytes, to: staging)
    }

    func commitExclusive(
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        if let commitGate {
            await commitGate.enterAndWait()
        }
        return await inner.commitExclusive(staging: staging, name: name, authorityGate: authorityGate)
    }

    func discard(staging: URL) async {
        if let discardGate {
            await discardGate.enterAndWait()
        }
        await inner.discard(staging: staging)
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

    @Test("S2: Stalled file commit fsync does not block control ping/pong on Host")
    func stalledBulkCommitDoesNotBlockControlPing() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-s2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let gate = StagingPauseGate()
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: downloadsDir, gate: gate)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            downloadsStaging: staging,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await gate.release()
                await client.close()
                await controller.stopHosting()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await client.sendFrame(
            WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                ).encode()
            )
        )
        _ = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .welcome = $0 {
                true
            } else {
                false
            }
        }

        let body = Data(repeating: 0x44, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let transferID = FileTransferID(UUID())
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("slow.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        _ = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case let .fileTransfer(.credit(id, _)) = $0 {
                id == transferID
            } else {
                false
            }
        }
        try await client.sendFrame(
            WireFrame(
                channel: .bulk,
                payload: BulkFrame.chunk(FileChunk(transferID: transferID, offset: 0, bytes: body)).encode()
            )
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(transferID).encode()))
        await gate.waitUntilEntered()

        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.ping(timestampMs: 777).encode()
        ))
        let pong = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(1)) {
            if case .pong(timestampMs: 777) = $0 {
                true
            } else {
                false
            }
        }
        #expect(pong)
        await gate.release()
    }

    @Test("S8: Enabling View-Only releases held keys before waiting on file commit cleanup")
    func viewOnlyReleasesHeldKeysBeforeFileCleanup() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-s8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let discardGate = StagingPauseGate()
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: downloadsDir, discardGate: discardGate)
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            downloadsStaging: staging,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await discardGate.release()
                await client.close()
                await controller.stopHosting()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await client.sendFrame(
            WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                ).encode()
            )
        )
        _ = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .welcome = $0 {
                true
            } else {
                false
            }
        }

        let sessionID = try #require(controller.activeSessionID)
        try await controller.inputEngine.handleInput(
            .key(scancode: 0, isDown: true, modifiers: []),
            sessionID: sessionID,
            sessionPhase: .active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        )
        #expect(injector.recordedActions().contains(.key(scancode: 0, isDown: true, modifiers: [])))

        let body = Data(repeating: 0x22, count: 32768)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let transferID = FileTransferID(UUID())
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("held.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        _ = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case let .fileTransfer(.credit(id, _)) = $0 {
                id == transferID
            } else {
                false
            }
        }
        try await client.sendFrame(
            WireFrame(
                channel: .bulk,
                payload: BulkFrame.chunk(FileChunk(transferID: transferID, offset: 0, bytes: Data(body.prefix(16384))))
                    .encode()
            )
        )
        let staged = await waitUntilTrue(timeout: .seconds(2)) {
            let dir = downloadsDir.appendingPathComponent(".vetro-staging", isDirectory: true)
            return !((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty
        }
        #expect(staged)

        let viewOnlyTask = Task {
            await controller.setViewOnly(true)
        }
        await discardGate.waitUntilEntered()
        let releasedBeforeDiscardFinishes = injector.recordedActions()
            .contains(.key(scancode: 0, isDown: false, modifiers: []))
        #expect(releasedBeforeDiscardFinishes)

        await discardGate.release()
        await viewOnlyTask.value
        #expect(!FileManager.default.fileExists(atPath: downloadsDir.appendingPathComponent("held.bin").path))
    }

    @Test("S3: Delayed setAudioEnabled(true) after mute cannot start capture without a live foreground lease")
    func muteThenEnableWithoutForegroundLeaseCannotStream() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let audioSource = HardeningStubAudioSource()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            audioSource: audioSource,
            audioForegroundLeaseDuration: .seconds(4),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await client.close()
                await controller.stopHosting()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await client.sendFrame(
            WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                ).encode()
            )
        )
        _ = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .welcome = $0 {
                true
            } else {
                false
            }
        }

        try await client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.clientActivity(.foreground).encode())
        )
        try await client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(true).encode())
        )
        let started = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .audioState(.streaming) = $0 {
                true
            } else {
                false
            }
        }
        #expect(started)

        try await client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(false).encode())
        )
        let muted = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .audioState(.silent(.notRequested)) = $0 {
                true
            } else {
                false
            }
        }
        #expect(muted)

        try await client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.setAudioEnabled(true).encode())
        )
        let stayedSilent = try await awaitControlPongOrWelcome(on: client, timeout: .seconds(2)) {
            if case .audioState(.silent(.clientInactive)) = $0 {
                true
            } else {
                false
            }
        }
        #expect(stayedSilent)
        #expect(await audioSource.isRunning == false)
    }

    private func waitUntilTrue(
        timeout: Duration,
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func awaitControlPongOrWelcome(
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
