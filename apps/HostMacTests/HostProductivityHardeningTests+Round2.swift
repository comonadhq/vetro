import CoreProtocol
import CryptoKit
import Foundation
import InputEngine
import NetworkAdapters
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
}
