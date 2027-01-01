import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host Biometric Re-confirm Flow", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostBiometricReconfirmTests {
    @Test("State machine enforces pairing, unlock, single pending prompt, and sanitized client name")
    func stateMachineEnforcesSecurityGuards() {
        var state = HostBiometricReconfirm()
        let key = NoisePrivateKey().publicKey
        let session = UUID()
        let t0 = ContinuousClock.now

        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: true,
            isPeerPaired: false,
            at: t0
        ) == .refused(.refusedNotPaired))

        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: false,
            isPeerPaired: true,
            at: t0
        ) == .refused(.refusedScreenLocked))

        let first = UUID()
        let shown = state.receive(
            BiometricReconfirmPrompt(
                requestID: first,
                sessionID: session,
                peerPublicKey: key,
                clientName: "Alex\niPhone\t16"
            ),
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0
        )
        #expect(shown == .shown(BiometricReconfirmPrompt(
            requestID: first,
            sessionID: session,
            peerPublicKey: key,
            clientName: "Alex iPhone 16"
        )))
        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0
        ) == .refused(.refusedPending))

        #expect(state.deny(requestID: first)?.requestID == first)
        #expect(state.prompt == nil)
    }

    @Test("State machine enforces 3-per-minute rate limit and clears prompt on screen lock")
    func stateMachineEnforcesRateLimitAndScreenLock() {
        var state = HostBiometricReconfirm()
        let key = NoisePrivateKey().publicKey
        let session = UUID()
        let t0 = ContinuousClock.now

        for offset in 0 ..< 3 {
            let id = UUID()
            let incoming = BiometricReconfirmPrompt(
                requestID: id,
                sessionID: session,
                peerPublicKey: key,
                clientName: "iPhone"
            )
            let outcome = state.receive(incoming, isScreenUnlocked: true, isPeerPaired: true, at: t0 + .seconds(offset))
            if case .shown = outcome {
                _ = state.cancel(requestID: id, sessionID: session)
            } else {
                Issue.record("Expected attempt \(offset + 1) within rate limit to succeed")
            }
        }

        let blocked = BiometricReconfirmPrompt(
            requestID: UUID(),
            sessionID: session,
            peerPublicKey: key,
            clientName: "iPhone"
        )
        #expect(
            state.receive(blocked, isScreenUnlocked: true, isPeerPaired: true, at: t0 + .seconds(10))
                == .refused(.refusedRateLimited)
        )

        let afterWindow = UUID()
        let resumed = BiometricReconfirmPrompt(
            requestID: afterWindow,
            sessionID: session,
            peerPublicKey: key,
            clientName: "iPhone"
        )
        if case let .shown(prompt) = state.receive(
            resumed,
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0 + .seconds(61)
        ) {
            #expect(prompt.requestID == afterWindow)
            #expect(state.lockScreen()?.requestID == afterWindow)
            #expect(state.prompt == nil)
        } else {
            Issue.record("Expected attempt after 60s window to succeed")
        }
    }

    @Test("Unlocked Mac pauses all remote input during confirmation and approves without erasing password")
    func unlockedMacPausesRemoteInputAndApprovesLocally() async throws {
        let secret = "Keep-This-Unlock-Secret-99!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let surface = try await harness.awaitNextSurfaceOutcome()
        try await showFirstPicture(on: harness.controller)
        try await harness.controller.enableRemoteUnlock(password: secret, enablePromptFill: true)

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }
        #expect(harness.controller.isRemoteInputPausedForLocalConfirmation)
        #expect(!harness.controller.isApprovalAllowed && harness.controller.hostClipboardSyncPausedForMac)

        let beforeInputCount = harness.injector.count()
        let click = try SurfaceInput(
            surfaceRevision: surface.surfaceRevision,
            event: .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        ).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: click))
        let pushID = UUID()
        try await harness.send(.clipboardPush(requestID: pushID, text: "blocked-during-reconfirm"))
        let pushDecision = try await harness.awaitMessage { message -> ClipboardPushResult? in
            guard case let .clipboardPushResult(id, decision) = message, id == pushID else { return nil }
            return decision
        }
        #expect(pushDecision == .viewOnly)
        #expect(harness.injector.count() == beforeInputCount)

        await harness.controller.resolveBiometricReconfirmApproval(requestID: requestID)
        let resultStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == requestID else { return nil }
            return status
        }
        #expect(resultStatus == .approved)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
        #expect(!harness.controller.isRemoteInputPausedForLocalConfirmation)

        #expect(harness.controller.biometricUnlock.isConfigured)
        #expect(harness.controller.unlockCoordinator.isPromptFillReady)

        try await harness.client.sendFrame(WireFrame(channel: .input, payload: click))
        try await waitUntil { harness.injector.count() > beforeInputCount }

        let auditText = try readAllAuditFiles(in: harness.auditDir)
        #expect(auditText.contains("\"biometric_reconfirm\""))
        #expect(auditText.contains("\"requested\""))
        #expect(auditText.contains("\"approved\""))
    }

    @Test("Locked Mac refuses biometric reconfirm immediately and screen lock closes an open prompt")
    func lockedMacRefusesAndScreenLockClosesPrompt() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        let lockedRequest = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: lockedRequest)))
        let lockedStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == lockedRequest else { return nil }
            return status
        }
        #expect(lockedStatus == .refusedScreenLocked)
        #expect(harness.controller.biometricReconfirm.prompt == nil)

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)

        let openRequest = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: openRequest)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == openRequest }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        let closedStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == openRequest else { return nil }
            return status
        }
        #expect(closedStatus == .refusedScreenLocked)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
    }

    @Test("Local denial returns denied and restores remote input")
    func localDenialReturnsDenied() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }

        await harness.controller.resolveBiometricReconfirmDenial(requestID: requestID)
        let status = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == requestID else { return nil }
            return status
        }
        #expect(status == .denied)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
        #expect(!harness.controller.isRemoteInputPausedForLocalConfirmation)
    }

    @Test("Pending Mac dialog approval denial is withdrawn with zero clicks during biometric confirmation")
    func pendingDialogDenialBlockedDuringConfirmation() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        var denyCalls = 0
        let prompt = try MacPromptApproval(
            prompt: .permission,
            title: "Allow Access",
            message: "An app wants access.",
            allowLabel: "Allow",
            denyLabel: "Don't Allow"
        )
        let askTask = Task { @MainActor in
            await harness.controller.askPhone(
                .macPrompt(prompt),
                onDeny: { _ in
                    denyCalls += 1
                    return .denied
                },
                act: { _ in .done }
            )
        }
        let sentRequest = try await harness.awaitMessage { message -> ApprovalRequest? in
            guard case let .approvalRequest(request) = message else { return nil }
            return request
        }

        let reconfirmID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: reconfirmID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == reconfirmID }
        #expect(!harness.controller.isApprovalAllowed)

        let denyAnswer = try ApprovalAnswer(id: sentRequest.id, nonce: sentRequest.nonce, decision: .denied)
        try await harness.send(.approvalAnswer(denyAnswer))
        let outcome = await askTask.value
        #expect(outcome == .ended(.withdrawn))
        #expect(denyCalls == 0)

        await harness.controller.resolveBiometricReconfirmDenial(requestID: reconfirmID)
    }

    @Test("Confirmation pause blocks Care, Power, FileDrop, and interactive access until closed")
    func confirmationPauseBlocksCarePowerFileDropAndInteractiveAccess() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let sessionID = try #require(harness.controller.activeSessionID)

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }

        #expect(harness.controller.manualInputBlock == .viewOnly)
        #expect(await harness.controller.evaluateInteractiveAccess(forSession: sessionID) == .refusedViewOnly)
        #expect(harness.controller.careAuthorityRefusalStatus(for: sessionID) == .refusedViewOnly)
        #expect(harness.controller.productivity.fileWriteAuthorityGate == nil)

        let lockReq = UUID()
        try await harness.send(.lockMac(requestID: lockReq))
        let lockResult = try await harness.awaitMessage { message -> PowerActionStatus? in
            if case let .powerActionResult(res) = message, res.requestID == lockReq { res.status } else { nil }
        }
        #expect(lockResult == .refusedViewOnly)
        #expect(!harness.powerPort.isScreenLockedForInput())

        await harness.controller.resolveBiometricReconfirmApproval(requestID: requestID)
        _ = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            if case let .biometricReconfirm(.result(id, status)) = message, id == requestID { status } else { nil }
        }
        #expect(harness.controller.manualInputBlock == nil)
        #expect(await harness.controller.evaluateInteractiveAccess(forSession: sessionID) == .allowed)
        #expect(harness.controller.careAuthorityRefusalStatus(for: sessionID) == nil)
        #expect(harness.controller.productivity.fileWriteAuthorityGate != nil)
    }

    private func waitUntil(
        attempts: Int = 200,
        condition: @MainActor () -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for biometric reconfirm condition")
    }

    private func readAllAuditFiles(in directory: URL) throws -> String {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        var text = ""
        while let fileURL = enumerator?.nextObject() as? URL {
            if fileURL.pathExtension == "jsonl", let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                text.append(content)
            }
        }
        return text
    }
}

extension HostBiometricReconfirmTests {
    @Test("Wire cancel and overlapping request dispatch during paused peer lookup and lock race refuses approval")
    func concurrentPrepCancelAndLockRaceRefuseCleanly() async throws {
        let race = try await ReconfirmRaceHarness.start(waitUntil: waitUntil)
        defer { Task { await race.stop() } }
        let (firstID, secondID, thirdID) = (UUID(), UUID(), UUID())

        await race.peerStore.pauseNextContainsPeer()
        try await race.sendWireReconfirm(.request(requestID: firstID))
        await race.peerStore.waitUntilContainsPeerPaused()

        try await race.sendWireReconfirm(.request(requestID: secondID))
        try await race.sendWireReconfirm(.cancel(requestID: firstID))
        try await waitUntil(attempts: 200) { race.controller.cancelledBiometricReconfirmRequestIDs.contains(firstID) }
        await race.peerStore.resumeContainsPeer()
        try await waitUntil(attempts: 200) { !race.controller.isRemoteInputPausedForLocalConfirmation }
        #expect(race.controller.biometricReconfirm.prompt == nil)

        try await race.sendWireReconfirm(.request(requestID: thirdID))
        try await waitUntil(attempts: 200) { race.controller.biometricReconfirm.prompt?.requestID == thirdID }

        await race.peerStore.setOnContainsPeer { race.powerPort.setScreenLocked(true) }
        await race.controller.resolveBiometricReconfirmApproval(requestID: thirdID)
        let statuses = try await race.receiveStatuses(until: thirdID)
        #expect(statuses[secondID] == .refusedPending)
        #expect(statuses[thirdID] == .refusedScreenLocked)
    }
}

@MainActor
private struct ReconfirmRaceHarness {
    let controller: HostSessionController
    let peerStore: GatedPeerStore
    let powerPort: UnlockTestPowerPort
    let client: ClientQuicTransport
    let sessionID: UUID
    let host: HostSessionArbiter
    let auditDir: URL

    static func start(waitUntil: (Int, @MainActor () -> Bool) async throws -> Void) async throws -> Self {
        let (hostKey, clientKey) = (NoisePrivateKey(), NoisePrivateKey())
        let peer = PairedPeer(
            id: "peer-race",
            name: "Owner iPhone",
            publicKey: clientKey.publicKey,
            pairedAtUnixSeconds: 1000
        )
        let powerPort = UnlockTestPowerPort(initialLocked: false)
        let peerStore = GatedPeerStore(initialPeers: [peer])
        let capture = CountingDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)],
            windows: []
        )
        let auditDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-reconfirm-race-\(UUID().uuidString)", isDirectory: true)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: capture,
            inputInjector: UnlockVerifyingHIDInjector(expectedPassword: nil) {},
            accessibilityChecker: MutableAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in capture.displayBounds.value },
            virtualDisplayManager: StubVirtualDisplayProvider(captureDouble: capture),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(powerControlPort: powerPort, sleepObserver: InertSystemSleepObserver()),
            careServices: HostCareServices(auditLog: HostAuditLog(directoryURL: auditDir)),
            unlockServices: HostUnlockServices(
                passwordStore: InMemoryHostUnlockPasswordStore(),
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver()
            ),
            localProtocolFeatures: .v1Baseline
        )
        try await controller.startHosting(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: hostKey.publicKey
        )
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
            ).encode()
        ))
        try await waitUntil(200) { controller.activeSessionWelcomeSent }
        return try Self(
            controller: controller,
            peerStore: peerStore,
            powerPort: powerPort,
            client: client,
            sessionID: #require(controller.activeSessionID),
            host: #require(controller.sessionArbiter),
            auditDir: auditDir
        )
    }

    func sendWireReconfirm(_ message: BiometricReconfirmMessage) async throws {
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.biometricReconfirm(message).encode()
        ))
    }

    func receiveStatuses(until targetID: UUID) async throws -> [UUID: BiometricReconfirmStatus] {
        var statuses: [UUID: BiometricReconfirmStatus] = [:]
        for _ in 0 ..< 20 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .biometricReconfirm(.result(id, status)) = try? ControlMessage.decode(frame.payload) {
                statuses[id] = status
                if statuses[targetID] != nil { break }
            }
        }
        return statuses
    }

    func stop() async { await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: auditDir)
    }
}

private actor GatedPeerStore: PeerStore {
    private let base: InMemoryPeerStore
    private var shouldPause = false
    private var isPaused = false
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var resumeGate: CheckedContinuation<Void, Never>?
    private var onContainsPeer: (@Sendable () -> Void)?

    init(initialPeers: [PairedPeer]) { base = InMemoryPeerStore(initialPeers: initialPeers) }
    func pauseNextContainsPeer() { (shouldPause, isPaused) = (true, false) }
    func setOnContainsPeer(_ action: (@Sendable () -> Void)?) { onContainsPeer = action }
    func waitUntilContainsPeerPaused() async { if !isPaused { await withCheckedContinuation { pausedWaiter = $0 } } }
    func resumeContainsPeer() {
        isPaused = false
        resumeGate?.resume()
        resumeGate = nil
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] { try await base.loadPeers() }
    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) { try await base.savePeer(peer) }
    func updateTailnetNodeID(_ id: TailnetStableNodeID, ofPeerWith key: NoisePublicKey)
        async throws(NetworkAdapterError) { try await base.updateTailnetNodeID(id, ofPeerWith: key) }
    func clearTailnetNodeIDs() async throws(NetworkAdapterError) { try await base.clearTailnetNodeIDs() }
    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        try await base.revokePeer(publicKey: publicKey)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        if shouldPause {
            (shouldPause, isPaused) = (false, true)
            pausedWaiter?.resume()
            pausedWaiter = nil
            await withCheckedContinuation { resumeGate = $0 }
        }
        onContainsPeer?()
        return try await base.containsPeer(publicKey: publicKey)
    }
}
