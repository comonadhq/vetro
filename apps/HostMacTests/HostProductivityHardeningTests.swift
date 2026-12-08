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
    private let gate: StagingPauseGate

    init(downloadsDirectory: URL, gate: StagingPauseGate) {
        inner = LocalDownloadsStaging(downloadsDirectory: downloadsDirectory)
        self.gate = gate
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
        await gate.enterAndWait()
        return await inner.commitExclusive(staging: staging, name: name, authorityGate: authorityGate)
    }

    func discard(staging: URL) async {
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
