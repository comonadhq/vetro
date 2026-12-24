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
        #expect(await waitUntilTrue(timeout: .seconds(2)) {
            rig.injector.recordedActions().contains(.key(scancode: 0, isDown: false, modifiers: []))
        })

        await audioStopGate.release()
        await retireTask.value
    }

    @Test("S18: Cancelling one file transfer preserves interactive Session grant for later offers")
    func cancellingOneFileTransferPreservesSessionGrantForLaterOffers() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let firstBody = Data(repeating: 0x31, count: 4096)
        let firstOffer = try makeHardeningOffer(name: "cancelled.bin", body: firstBody)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(firstOffer).encode()))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(firstOffer.transferID, creditLimit: 4096))
        }
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.cancel(firstOffer.transferID, .cancelledByClient).encode()
        ))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.failed(firstOffer.transferID, .cancelledByClient))
        }

        let secondBody = Data(repeating: 0x32, count: 4096)
        let secondOffer = try makeHardeningOffer(name: "second.bin", body: secondBody)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(secondOffer).encode()))
        let secondCredit = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(secondOffer.transferID, creditLimit: 4096))
        }
        #expect(secondCredit)
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: secondOffer.transferID, offset: 0, bytes: secondBody))
                .encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.complete(secondOffer.transferID).encode()
        ))
        let secondSaved = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.saved(secondOffer.transferID, savedName: "second.bin"))
        }
        #expect(secondSaved)
    }

    @Test("S19: Reusing a FileTransferID saves the new file instead of returning the previous commit result")
    func reusedTransferIDSavesNewFileInsteadOfReturningPreviousCommit() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let reusedID = FileTransferID(UUID())
        let firstBody = Data(repeating: 0x41, count: 4096)
        let firstOffer = try makeHardeningOffer(id: reusedID, name: "reused.bin", body: firstBody)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(firstOffer).encode()))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(reusedID, creditLimit: 4096))
        }
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: reusedID, offset: 0, bytes: firstBody)).encode()
        ))
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(reusedID).encode()))
        let firstSaved = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.saved(reusedID, savedName: "reused.bin"))
        }
        #expect(firstSaved)

        let secondBody = Data(repeating: 0x42, count: 4096)
        let secondOffer = try makeHardeningOffer(id: reusedID, name: "reused.bin", body: secondBody)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(secondOffer).encode()))
        _ = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(reusedID, creditLimit: 4096))
        }
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: reusedID, offset: 0, bytes: secondBody)).encode()
        ))
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(reusedID).encode()))
        let expectedSecondName = secondOffer.name.candidate(attempt: 1)
        let secondSaved = try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.saved(reusedID, savedName: expectedSecondName))
        }
        #expect(secondSaved)
        let secondURL = rig.downloadsDir.appendingPathComponent(expectedSecondName)
        #expect(try Data(contentsOf: secondURL) == secondBody)
    }

    @Test("S20: Earlier productivity teardown after await does not revoke a newer write grant")
    func earlierCleanupAfterAwaitDoesNotRevokeNewerWriteGrant() async throws {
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

        let cleanupTask = Task { await rig.controller.stopProductivity(forSession: sessionID) }
        await audioStopGate.waitUntilEntered()

        rig.controller.refreshFileWriteAuthorityGate()
        let newerGate = try #require(rig.controller.productivity.fileWriteAuthorityGate?.gate)
        #expect(!newerGate.isRevoked)

        await audioStopGate.release()
        await cleanupTask.value
        #expect(!newerGate.isRevoked)
        #expect(rig.controller.productivity.fileWriteAuthorityGate?.gate === newerGate)
    }

    @Test("S8: Held inputs release on disconnect even while commit holds the grant mutex")
    func disconnectReleasesHeldInputsWhileCommitHoldsGrantMutex() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let sessionID = try #require(rig.controller.activeSessionID)
        #expect(await waitUntilTrue(timeout: .seconds(2)) {
            rig.controller.productivity.fileWriteAuthorityGate != nil
        })
        let grant = try #require(rig.controller.productivity.fileWriteAuthorityGate?.gate)
        try await rig.controller.inputEngine.handleInput(
            .key(scancode: 0, isDown: true, modifiers: []),
            sessionID: sessionID,
            sessionPhase: .active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        )
        #expect(rig.injector.recordedActions().contains(.key(scancode: 0, isDown: true, modifiers: [])))

        let releaseMutex = DispatchSemaphore(value: 0)
        let mutexReleased = Mutex(false)
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                _ = grant.commitIfAuthorized(attemptToken: UUID()) {
                    entered.resume()
                    releaseMutex.wait()
                    mutexReleased.withLock { $0 = true }
                    return .storageFailed
                }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(2)) {
            releaseMutex.signal()
        }
        defer { releaseMutex.signal() }

        let retireTask = Task { @MainActor in
            await rig.controller.retireSessionSurface(sessionID, releaseInputReason: .disconnect)
        }
        let releasedWhileMutexHeld = await waitUntilTrue(timeout: .seconds(1)) {
            !mutexReleased.withLock { $0 }
                && rig.injector.recordedActions().contains(.key(scancode: 0, isDown: false, modifiers: []))
        }
        #expect(releasedWhileMutexHeld)
        releaseMutex.signal()
        await retireTask.value
    }

    @Test("S24: Detaching the write grant flips revocation synchronously without waiting on link mutex")
    func detachingWriteGrantBlocksNewCommitsImmediatelyBeforeReturning() async throws {
        let rig = try await makeHardeningRig(negotiateHello: true)
        defer { Task { await rig.tearDown() } }

        let sessionID = try #require(rig.controller.activeSessionID)
        #expect(await waitUntilTrue(timeout: .seconds(2)) {
            rig.controller.productivity.fileWriteAuthorityGate != nil
        })
        let grant = try #require(rig.controller.productivity.fileWriteAuthorityGate?.gate)
        let releaseLink = DispatchSemaphore(value: 0)
        let linkDone = DispatchSemaphore(value: 0)
        let linkWaitTimedOut = Mutex(false)
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                _ = grant.commitIfAuthorized(attemptToken: UUID()) {
                    entered.resume()
                    if releaseLink.wait(timeout: .now() + .seconds(2)) == .timedOut {
                        linkWaitTimedOut.withLock { $0 = true }
                    }
                    return .storageFailed
                }
                linkDone.signal()
            }
        }
        defer { releaseLink.signal() }

        let detached = rig.controller.detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
        #expect(grant.isRevoked)

        releaseLink.signal()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                linkDone.wait()
                done.resume()
            }
        }
        #expect(!linkWaitTimedOut.withLock { $0 })
        let nextOutcome = grant.commitIfAuthorized(attemptToken: UUID()) {
            .committed(savedName: "sneaked.bin")
        }
        #expect(nextOutcome == .revoked)
        await detached.revokeTask?.value
    }

    @Test("S20: Re-enabling writes without an old gate does not spawn an unscoped revoke")
    func reEnablingWritesWithoutOldGateDoesNotSpawnUnscopedRevoke() async throws {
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

        await rig.controller.setViewOnly(true)
        #expect(rig.controller.productivity.fileWriteAuthorityGate == nil)
        let emptyDetach = rig.controller.detachAndBeginRevokingFileWriteGrant()
        #expect(emptyDetach.revokeTask == nil)

        let cleanupTask = Task { await rig.controller.stopProductivity(forSession: sessionID) }
        await audioStopGate.waitUntilEntered()
        await rig.controller.setViewOnly(false)
        let freshGate = try #require(rig.controller.productivity.fileWriteAuthorityGate?.gate)
        let body = Data(repeating: 0x62, count: 4096)
        let offer = try makeHardeningOffer(name: "after-reenable.bin", body: body)
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.credit(offer.transferID, creditLimit: 4096))
        })

        await audioStopGate.release()
        await cleanupTask.value
        #expect(!freshGate.isRevoked)
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.chunk(FileChunk(transferID: offer.transferID, offset: 0, bytes: body)).encode()
        ))
        try await rig.client.sendFrame(WireFrame(
            channel: .bulk,
            payload: BulkFrame.complete(offer.transferID).encode()
        ))
        #expect(try await awaitControl(on: rig.client, timeout: .seconds(2)) {
            $0 == .fileTransfer(.saved(offer.transferID, savedName: "after-reenable.bin"))
        })
    }

    @Test("Stop hosting bounds stalled audio and link cleanup before stopping video and server")
    func stopHostingBoundsStalledProductivityCleanupAndStopsVideoAndServer() async throws {
        let audioStopGate = StagingPauseGate()
        let rig = try await makeHardeningRig(audioStopGate: audioStopGate, negotiateHello: true)
        rig.controller.teardownStepCap = .milliseconds(20)
        let releaseLink = DispatchSemaphore(value: 0)
        defer {
            releaseLink.signal()
            Task {
                await audioStopGate.release()
                await rig.tearDown()
            }
        }

        let arbiter = try #require(rig.controller.sessionArbiter)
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
        #expect(await rig.controller.captureCoordinator.isCapturing)

        let grant = try #require(rig.controller.productivity.fileWriteAuthorityGate?.gate)
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                _ = grant.commitIfAuthorized(attemptToken: UUID()) {
                    entered.resume()
                    _ = releaseLink.wait(timeout: .now() + .seconds(3))
                    return .storageFailed
                }
            }
        }

        await rig.controller.stopHosting(teardownDeadline: ContinuousClock.now + .milliseconds(450))
        #expect(await !rig.controller.captureCoordinator.isCapturing)
        #expect(await arbiter.activeSessionID == nil)
        releaseLink.signal()
        await audioStopGate.release()
    }

    func makeHardeningOffer(
        id: FileTransferID = FileTransferID(UUID()),
        name: String,
        body: Data
    ) throws -> FileOffer {
        try FileOffer(
            transferID: id,
            name: TransferBasename(name),
            size: FileByteCount(UInt64(body.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: body)))
        )
    }
}
