import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

@Suite("Host Live Accessibility Revocation Tests", .serialized)
@MainActor
struct HostLiveAccessibilityRevocationTests {
    @Test("Live Accessibility revocation blocks Care confirm with zero HID input [control:host-live-tcc-care]")
    func liveAccessibilityRevocationBlocksCareConfirmWithZeroHIDInput() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }

        let previewRequestID = UUID()
        try await sendControlMessage(
            .requestCarePreview(requestID: previewRequestID, target: .cleanup),
            on: rig.client
        )
        let preview = try await receiveControlMessage(on: rig.client) { message -> CleanupPreviewPayload? in
            if case let .carePreview(.cleanup(cleanupPreview)) = message {
                return cleanupPreview
            }
            return nil
        }
        #expect(preview.entries.isEmpty == false)

        rig.accessChecker.setTrusted(false)

        let confirmRequestID = UUID()
        try await sendControlMessage(
            .confirmCarePreview(requestID: confirmRequestID, previewID: preview.previewID, kind: .cleanup),
            on: rig.client
        )
        let (result, sawInputDisabled) = try await receiveControlWithInputDisabled(on: rig.client) { message in
            if case let .careActionResult(actionResult) = message, actionResult.requestID == confirmRequestID {
                return actionResult
            }
            return nil
        }

        #expect(result.status == .refusedViewOnly)
        #expect(sawInputDisabled)
        #expect(rig.controller.isForcedViewOnly)
        #expect(rig.controller.isViewOnly)
        #expect(rig.controller.accessibilityPermission == .notAllowed)
        #expect(FileManager.default.fileExists(atPath: rig.careFixture.cacheFile.path))
    }

    @Test("Live Accessibility revocation blocks Power lock and sleep with zero HID input [control:host-live-tcc-power]")
    func liveAccessibilityRevocationBlocksPowerLockAndSleepWithZeroHIDInput() async throws {
        let lockRig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await lockRig.tearDown() } }
        lockRig.accessChecker.setTrusted(false)

        let lockID = UUID()
        try await sendControlMessage(.lockMac(requestID: lockID), on: lockRig.client)
        let (lockResult, lockDisabled) = try await receiveControlWithInputDisabled(on: lockRig.client) { message in
            if case let .powerActionResult(result) = message, result.requestID == lockID {
                return result
            }
            return nil
        }
        #expect(lockResult == PowerActionResult(requestID: lockID, action: .lock, status: .refusedViewOnly))
        #expect(lockDisabled)
        #expect(lockRig.powerPort.lockCallCount() == 0)
        #expect(lockRig.controller.isForcedViewOnly)

        let sleepRig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await sleepRig.tearDown() } }
        sleepRig.accessChecker.setTrusted(false)

        let sleepID = UUID()
        try await sendControlMessage(.sleepMac(requestID: sleepID), on: sleepRig.client)
        let (sleepResult, sleepDisabled) = try await receiveControlWithInputDisabled(on: sleepRig.client) { message in
            if case let .powerActionResult(result) = message, result.requestID == sleepID {
                return result
            }
            return nil
        }
        #expect(sleepResult == PowerActionResult(requestID: sleepID, action: .sleep, status: .refusedViewOnly))
        #expect(sleepDisabled)
        #expect(sleepRig.powerPort.sleepCallCount() == 0)
        #expect(sleepRig.controller.isForcedViewOnly)
    }

    @Test("Live TCC loss blocks File Drop, Clipboard, Virtual Display [control:host-live-tcc-surfaces]")
    func liveAccessibilityRevocationBlocksFileDropClipboardAndVirtualDisplay() async throws {
        try await verifyFileDropBlockedAfterLiveRevocation()
        try await verifyClipboardPushBlockedAfterLiveRevocation()
        try await verifyVirtualDisplayBlockedAfterLiveRevocation()
    }

    @Test("New Session after live TCC loss gets view-only welcome [control:host-live-tcc-welcome]")
    func newlyConnectedSessionAfterLiveAccessibilityRevocationReceivesWelcomeWithInputDisabled() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }

        await rig.client.close()
        try await waitUntilMain { rig.controller.activeSessionID == nil }
        #expect(rig.controller.isForcedViewOnly == false)

        rig.accessChecker.setTrusted(false)

        let port = try #require(rig.controller.listeningPort)
        let offer = try await rig.controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let nextClient = ClientQuicTransport()
        defer { Task { await nextClient.close() } }
        _ = try await nextClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: rig.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Reconnect iPad"
        )
        let welcomeInputEnabled = try await sendHelloAndAwaitWelcome(
            on: nextClient,
            deviceName: "Reconnect iPad",
            supportsHEVC: true
        )

        #expect(welcomeInputEnabled == false)
        #expect(rig.controller.isForcedViewOnly)
        #expect(rig.controller.isViewOnly)
        #expect(rig.controller.accessibilityPermission == .notAllowed)
    }

    @Test("Accessibility notification forces view-only and drops stale epochs [control:host-live-tcc-observer]")
    func accessibilityNotificationForcesViewOnlyImmediatelyAndStopsOnHostStop() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }
        #expect(rig.accessObserver.isObserving)
        let firstEpochCallback = try #require(rig.accessObserver.lastCallback)

        rig.accessChecker.setTrusted(false)
        rig.accessObserver.postChange()

        try await waitUntilMain { rig.controller.isForcedViewOnly }
        let inputUpdate = try await receiveControlMessage(on: rig.client) { message -> Bool? in
            if case let .setInputEnabled(enabled) = message { return enabled }
            return nil
        }
        #expect(inputUpdate == false && rig.controller.isViewOnly)
        #expect(rig.controller.accessibilityPermission == .notAllowed)

        let center = NotificationCenter()
        let systemObserver = SystemAccessibilityPermissionObserver(notificationCenter: center)
        let notificationName = SystemAccessibilityPermissionObserver.accessibilityNotificationName
        #expect(notificationName.rawValue == "com.apple.accessibility.api")
        var observedCount = 0
        systemObserver.startObserving { observedCount += 1 }
        center.post(name: notificationName, object: nil)
        #expect(observedCount == 1)
        systemObserver.stopObserving()
        center.post(name: notificationName, object: nil)
        #expect(observedCount == 1)

        await rig.controller.stopHosting()
        #expect(rig.accessObserver.isObserving == false && rig.accessObserver.stopCount >= 1)
        rig.accessChecker.setTrusted(true)
        try await rig.controller.startHosting(port: 0)
        #expect(rig.controller.isForcedViewOnly == false)

        rig.accessChecker.setTrusted(false)
        let checksBeforeStale = rig.accessChecker.checkCount()
        firstEpochCallback()
        await rig.controller.handleAccessibilityPermissionChanged(expectedEpoch: 0)
        try await waitUntilMain { rig.accessObserver.isObserving }
        #expect(rig.accessChecker.checkCount() == checksBeforeStale)
        #expect(rig.controller.isForcedViewOnly == false)

        rig.accessObserver.postChange()
        try await waitUntilMain { rig.controller.isForcedViewOnly }
    }

    @Test("View-only toggle and interactive access monad laws match state and frames [control:host-live-tcc-laws]")
    func setViewOnlyFalseAndInteractiveAccessChecksFailClosedOnLiveRevocation() async throws {
        try await verifyLeftAndRightIdentityLaws()
        try await verifyAssociativityLawWithEquivalentHostStateAndFrames()
    }
}

private extension HostLiveAccessibilityRevocationTests {
    struct HostPolicySnapshot: Equatable {
        let decision: InteractiveAccessDecision
        let isForcedViewOnly: Bool
        let isViewOnly: Bool
        let careGateArmed: Bool
        let fileGateActive: Bool
        let frames: [ControlMessage]
    }

    func verifyLeftAndRightIdentityLaws() async throws {
        let rigL = try await LiveAccessibilityRig.makeConnected()
        let rigR = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rigL.tearDown()
            await rigR.tearDown()
        } }
        let sidL = try #require(rigL.controller.activeSessionID)
        let sidR = try #require(rigR.controller.activeSessionID)

        rigL.accessChecker.setTrusted(false)
        rigR.accessChecker.setTrusted(false)
        let leftDec = await InteractiveAccessDecision.allowed.then {
            await rigL.controller.evaluateInteractiveAccess(forSession: sidL)
        }
        let directDec = await rigR.controller.evaluateInteractiveAccess(forSession: sidR)
        let snapL = try await capturePolicySnapshot(rigL, sessionID: sidL, decision: leftDec)
        let snapR = try await capturePolicySnapshot(rigR, sessionID: sidR, decision: directDec)
        #expect(snapL == snapR && snapL.decision == .refusedViewOnly)
        #expect(snapL.isForcedViewOnly && !snapL.careGateArmed && !snapL.fileGateActive)
        #expect(snapL.frames == [.setInputEnabled(false), .inputBlock(.accessibilityMissing)])
        #expect(await rigL.controller.ensureAccessibilityTrustedOrForceViewOnly() == false)

        let rigRight = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rigRight.tearDown() } }
        let sidRight = try #require(rigRight.controller.activeSessionID)
        let trustedRight = await rigRight.controller.evaluateInteractiveAccess(forSession: sidRight).then { .allowed }
        #expect(trustedRight == .allowed)
        await rigRight.controller.setViewOnly(true)
        rigRight.accessChecker.setTrusted(false)
        await rigRight.controller.setViewOnly(false)
        #expect(rigRight.controller.isForcedViewOnly && rigRight.controller.isViewOnly)
        let refusedRight = await rigRight.controller.evaluateInteractiveAccess(forSession: sidRight).then { .allowed }
        #expect(refusedRight == .refusedViewOnly)
        await rigRight.controller.stopHosting()
        let stoppedRight = await rigRight.controller.evaluateInteractiveAccess(forSession: sidRight).then { .allowed }
        #expect(stoppedRight == .sessionUnavailable)
    }

    func verifyAssociativityLawWithEquivalentHostStateAndFrames() async throws {
        let rigL = try await LiveAccessibilityRig.makeConnected()
        let rigR = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rigL.tearDown()
            await rigR.tearDown()
        } }
        let sidL = try #require(rigL.controller.activeSessionID)
        let sidR = try #require(rigR.controller.activeSessionID)

        let decL = await (
            rigL.controller.evaluateInteractiveAccess(forSession: sidL).then {
                rigL.accessChecker.setTrusted(false)
                return await rigL.controller.evaluateInteractiveAccess(forSession: sidL)
            }
        ).then {
            await rigL.controller.evaluateInteractiveAccess(forSession: sidL)
        }
        let decR = await rigR.controller.evaluateInteractiveAccess(forSession: sidR).then {
            rigR.accessChecker.setTrusted(false)
            return await rigR.controller.evaluateInteractiveAccess(forSession: sidR).then {
                await rigR.controller.evaluateInteractiveAccess(forSession: sidR)
            }
        }
        let snapL = try await capturePolicySnapshot(rigL, sessionID: sidL, decision: decL)
        let snapR = try await capturePolicySnapshot(rigR, sessionID: sidR, decision: decR)
        #expect(snapL == snapR && snapL.decision == .refusedViewOnly)
        #expect(snapL.isForcedViewOnly && !snapL.careGateArmed && !snapL.fileGateActive)
        #expect(snapL.frames == [.setInputEnabled(false), .inputBlock(.accessibilityMissing)])
    }

    func capturePolicySnapshot(
        _ rig: LiveAccessibilityRig,
        sessionID: UUID,
        decision: InteractiveAccessDecision
    ) async throws -> HostPolicySnapshot {
        let pong = ControlMessage.pong(timestampMs: 1)
        try await sendControlMessage(.ping(timestampMs: 1), on: rig.client)
        var frames: [ControlMessage] = []
        while frames.last != pong {
            let wire = try await rig.client.receiveFrame()
            if wire.channel == .control {
                try frames.append(ControlMessage.decode(wire.payload))
            }
        }
        frames.removeLast()
        let careArmed = rig.controller.care.authorityGate.captureConfirmGrant(for: sessionID) != nil
        let fileActive = rig.controller.productivity.fileWriteAuthorityGate.map { !$0.gate.isRevoked } ?? false
        return HostPolicySnapshot(
            decision: decision,
            isForcedViewOnly: rig.controller.isForcedViewOnly,
            isViewOnly: rig.controller.isViewOnly,
            careGateArmed: careArmed,
            fileGateActive: fileActive,
            frames: frames
        )
    }

    func verifyFileDropBlockedAfterLiveRevocation() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }
        rig.accessChecker.setTrusted(false)

        let transferID = FileTransferID(UUID())
        let body = Data(repeating: 0x5A, count: 4096)
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("secret.txt"),
            size: FileByteCount(UInt64(body.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: body)))
        )
        let framePayload = try BulkFrame.offer(offer).encode()
        try await rig.client.sendFrame(WireFrame(channel: .bulk, payload: framePayload))

        let (status, sawInputDisabled) = try await receiveControlWithInputDisabled(on: rig.client) { message in
            if case let .fileTransfer(fileStatus) = message {
                return fileStatus
            }
            return nil
        }
        #expect(status == .failed(transferID, .viewOnly))
        #expect(sawInputDisabled)
        #expect(rig.controller.isForcedViewOnly)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: rig.downloadsDir.path)) ?? []
        #expect(contents.isEmpty)
    }

    func verifyClipboardPushBlockedAfterLiveRevocation() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }
        rig.accessChecker.setTrusted(false)

        let pushID = UUID()
        try await sendControlMessage(.clipboardPush(requestID: pushID, text: "blocked paste"), on: rig.client)
        let (result, sawInputDisabled) = try await receiveControlWithInputDisabled(on: rig.client) { message in
            if case let .clipboardPushResult(id, decision) = message, id == pushID {
                return decision
            }
            return nil
        }
        #expect(result == .viewOnly)
        #expect(sawInputDisabled)
        #expect(rig.pasteboard.writeCount == 0)
        #expect(rig.controller.isForcedViewOnly)
    }

    func verifyVirtualDisplayBlockedAfterLiveRevocation() async throws {
        let rig = try await LiveAccessibilityRig.makeConnected()
        defer { Task { await rig.tearDown() } }
        rig.accessChecker.setTrusted(false)

        let requestID = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendControlMessage(
            .configureVirtualDisplay(
                requestID: requestID,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: rig.client
        )
        let (outcome, sawInputDisabled) = try await receiveControlWithInputDisabled(on: rig.client) { message in
            if case let .surfaceChanged(surfaceOutcome) = message, surfaceOutcome.requestID == requestID {
                return surfaceOutcome
            }
            return nil
        }
        #expect(outcome.rejection == .viewOnlyBlocked && sawInputDisabled && rig.controller.isForcedViewOnly)
        #expect(await rig.virtualDisplay.activeID == nil)
    }

    func sendControlMessage(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func receiveControlMessage<T>(on client: ClientQuicTransport, matching: (ControlMessage) -> T?) async throws -> T {
        for _ in 0 ..< 12 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control, let message = try? ControlMessage.decode(frame.payload),
               let matched = matching(message) {
                return matched
            }
        }
        throw NetworkAdapterError.connectionClosed
    }

    func receiveControlWithInputDisabled<T>(
        on client: ClientQuicTransport,
        matching: (ControlMessage) -> T?
    ) async throws -> (T, Bool) {
        var matchedValue: T?
        var sawInputDisabled = false
        for _ in 0 ..< 16 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            guard frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) else { continue }
            if message == .setInputEnabled(false) { sawInputDisabled = true }
            if matchedValue == nil, let matched = matching(message) { matchedValue = matched }
            if let value = matchedValue, sawInputDisabled { return (value, true) }
        }
        if let value = matchedValue { return (value, sawInputDisabled) }
        throw NetworkAdapterError.connectionClosed
    }
}
