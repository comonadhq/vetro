import CoreProtocol
import CryptoKit
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

extension HostProductivityHardeningTests {
    @Test("S1: Peer revocation blocks in-flight file commit before audio teardown completes")
    func peerRevocationBlocksCommitBeforeAudioTeardownCompletes() async throws {
        let commitGate = StagingPauseGate()
        let audioStopGate = StagingPauseGate()
        let rig = try await makeHardeningRig(
            commitGate: commitGate,
            audioStopGate: audioStopGate,
            negotiateHello: true
        )
        defer { Task { await rig.tearDown() } }

        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.clientActivity(.foreground).encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setAudioEnabled(true).encode()
        ))
        #expect(await waitUntilTrue(timeout: .seconds(2)) {
            if case .streaming = rig.controller.audioStreamState {
                true
            } else {
                false
            }
        })

        let body = Data(repeating: 0x55, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let transferID = FileTransferID(UUID())
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("revoked.bin"),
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
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: transferID, offset: 0, bytes: body)).encode()
        ))
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(transferID).encode()))
        await commitGate.waitUntilEntered()

        let peer = try #require(rig.controller.pairedPeers.first)
        let revokeTask = Task { try await rig.controller.revokePeer(peer) }
        await audioStopGate.waitUntilEntered()

        await commitGate.release()
        try await Task.sleep(for: .milliseconds(50))
        let destURL = rig.downloadsDir.appendingPathComponent("revoked.bin")
        #expect(!FileManager.default.fileExists(atPath: destURL.path))

        await audioStopGate.release()
        try await revokeTask.value
        #expect(!FileManager.default.fileExists(atPath: destURL.path))
    }

    @Test("S7: View-Only after link() saves the file reports saved instead of failure")
    func viewOnlyAfterLinkSavesFileReportsSavedNotFailure() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-s7-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let postCommitGate = StagingPauseGate()
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: downloadsDir, postCommitGate: postCommitGate)
        let statuses = Mutex<[FileTransferStatus]>([])
        let receiver = HostFileReceiver(staging: staging) { status, _ in
            statuses.withLock { $0.append(status) }
        }
        let sessionID = UUID()
        let body = Data(repeating: 0x77, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let offer = try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("already-linked.txt"),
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
        await postCommitGate.waitUntilEntered()
        await receiver.revoke(sessionID: sessionID, failure: .viewOnly, notifyClient: true)
        await postCommitGate.release()
        await completeTask.value

        let destURL = downloadsDir.appendingPathComponent("already-linked.txt")
        #expect(FileManager.default.fileExists(atPath: destURL.path))
        let recorded = statuses.withLock { $0 }
        #expect(recorded.contains(.saved(offer.transferID, savedName: "already-linked.txt")))
        #expect(!recorded.contains {
            if case .failed = $0 {
                true
            } else {
                false
            }
        })
    }

    @Test("S8: Disconnect releases held keys before waiting on audio or file cleanup")
    func disconnectReleasesHeldKeysBeforeAudioCleanup() async throws {
        let audioStopGate = StagingPauseGate()
        let rig = try await makeHardeningRig(audioStopGate: audioStopGate, negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let sessionID = try #require(rig.controller.activeSessionID)
        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.clientActivity(.foreground).encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setAudioEnabled(true).encode()
        ))
        #expect(await waitUntilTrue(timeout: .seconds(2)) {
            if case .streaming = rig.controller.audioStreamState {
                true
            } else {
                false
            }
        })

        try await rig.controller.inputEngine.handleInput(
            .key(scancode: 0, isDown: true, modifiers: []),
            sessionID: sessionID,
            sessionPhase: .active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        )
        #expect(rig.injector.recordedActions().contains(.key(scancode: 0, isDown: true, modifiers: [])))

        let retireTask = Task {
            await rig.controller.retireSessionSurface(sessionID, releaseInputReason: .disconnect)
        }
        await audioStopGate.waitUntilEntered()
        #expect(rig.injector.recordedActions().contains(.key(scancode: 0, isDown: false, modifiers: [])))

        await audioStopGate.release()
        await retireTask.value
    }
}
