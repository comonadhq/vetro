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

@Suite("Host Live Accessibility Race Hardening Tests", .serialized)
@MainActor
struct HostLiveAccessibilityRaceTests {
    @Test("File Drop revocation after final chunk blocks exclusive link [control:host-live-tcc-file-commit]")
    func fileDropRevocationAfterFinalChunkBlocksExclusiveLink() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-live-tcc-commit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let staging = GatedDownloadsStaging(downloadsDirectory: downloadsDir)
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let (controller, client) = try await startConnectedController(
            accessChecker: accessChecker,
            downloadsStaging: staging
        )
        defer { Task { await client.close()
            await controller.stopHosting()
        } }
        try await showFirstPicture(on: controller)

        let transferID = FileTransferID(UUID())
        let body = Data(repeating: 0x42, count: 4096)
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("revoked.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: body)))
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        let credit = try await awaitMatchingControl(on: client) { message -> FileTransferStatus? in
            if case let .fileTransfer(status) = message { return status }
            return nil
        }
        #expect(credit == .credit(transferID, creditLimit: 4096))

        await staging.armCommitPause()
        let chunk = try FileChunk(transferID: transferID, offset: 0, bytes: body)
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.chunk(chunk).encode()))
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(transferID).encode()))
        await staging.waitForCommitEntry()

        accessChecker.setTrusted(false)
        await staging.finishCommit()

        let (fileFailure, sawDisabled) = try await awaitControlAndDisabled(on: client) { message in
            if case let .fileTransfer(status) = message { return status }
            return nil
        }
        #expect(fileFailure == .failed(transferID, .viewOnly) && sawDisabled && controller.isForcedViewOnly)
        let committedFiles = ((try? FileManager.default.contentsOfDirectory(atPath: downloadsDir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
        #expect(committedFiles.isEmpty)
    }

    @Test("Welcome rechecks trust after queue wait and at control writer [control:host-live-tcc-welcome-writer]")
    func welcomeRechecksLiveTrustAfterQueueWaitAndAtControlWriter() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let (controller, firstClient) = try await startConnectedController(accessChecker: accessChecker)
        let hostKey = try #require(controller.hostPublicKey)
        await firstClient.close()
        try await waitUntilMain { controller.activeSessionID == nil }

        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let nextClient = ClientQuicTransport()
        defer { Task { await nextClient.close()
            await controller.stopHosting()
        } }
        _ = try await nextClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Queued iPad"
        )
        try await waitUntilMain { controller.activeSessionID != nil }

        let queueGate = GateSignal()
        let holdTask = Task { @MainActor in
            await controller.serializeOnInputPolicyQueue {
                await queueGate.signalEnteredAndWait()
            }
        }
        await queueGate.waitUntilEntered()

        let checksBeforeHello = accessChecker.checkCount()
        let helloPayload = try ControlMessage.hello(HelloPayload(deviceName: "Queued iPad", supportsHEVC: true))
            .encode()
        try await nextClient.sendFrame(WireFrame(channel: .control, payload: helloPayload))
        try await waitUntilMain {
            controller.activePeerName == "Queued iPad" && accessChecker.checkCount() >= checksBeforeHello + 2
        }

        accessChecker.setTrusted(false)
        queueGate.release()
        await holdTask.value

        let welcome = try await awaitMatchingControl(on: nextClient) { message -> WelcomePayload? in
            if case let .welcome(payload) = message { return payload }
            return nil
        }
        #expect(welcome.inputEnabled == false && controller.isForcedViewOnly)
        try await verifyWelcomeControlWriterFallbackOnRevocation()
    }

    @Test("Queued setViewOnly(false) and surface publish refuse enable on loss [control:host-live-tcc-queue-races]")
    func queuedSetViewOnlyFalseAndSurfacePublishNeverEnableInputAfterRevocation() async throws {
        try await verifyQueuedSetViewOnlyFalseBlocksOnRevocation()
        try await verifyQueuedPublishSurfaceOutcomeBlocksOnRevocation()
    }

    @Test("Virtual Display driver rechecks trust on create and disable [control:host-live-tcc-vd-driver]")
    func virtualDisplayDriverBoundaryBlocksCreateAndDisableAfterRevocation() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [display])
        let driver = GatedVirtualDisplayDriver(captureDouble: captureDouble)
        let manager = VetroDisplayManager(driver: driver, serialStore: InMemoryHostSerialStore())
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let (controller, client) = try await startConnectedController(
            accessChecker: accessChecker,
            captureSource: captureDouble,
            virtualDisplayManager: manager
        )
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await verifyVirtualDisplayBlockedBeforeCreate(
            controller: controller,
            client: client,
            driver: driver,
            manager: manager,
            accessChecker: accessChecker
        )
        try await verifyVirtualDisplayReleasedWhenRevokedDuringCreate(
            controller: controller,
            client: client,
            driver: driver,
            manager: manager,
            accessChecker: accessChecker
        )
        try await verifyVirtualDisplayBlockedBeforeDisable(
            controller: controller,
            client: client,
            driver: driver,
            manager: manager,
            accessChecker: accessChecker
        )
    }
}

private extension HostLiveAccessibilityRaceTests {
    func verifyQueuedSetViewOnlyFalseBlocksOnRevocation() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let (controller, client) = try await startConnectedController(accessChecker: accessChecker)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }
        let sessionID = try #require(controller.activeSessionID)

        await controller.setViewOnly(true)
        _ = try await awaitMatchingControl(on: client) { message -> Bool? in
            if case let .setInputEnabled(enabled) = message, !enabled { return false }
            return nil
        }

        let queueGate = GateSignal()
        let holdTask = Task { @MainActor in
            await controller.serializeOnInputPolicyQueue {
                await queueGate.signalEnteredAndWait()
            }
        }
        await queueGate.waitUntilEntered()

        let checksBefore = accessChecker.checkCount()
        let unviewTask = Task { @MainActor in await controller.setViewOnly(false) }
        try await waitUntilMain { accessChecker.checkCount() > checksBefore }
        accessChecker.setTrusted(false)
        queueGate.release()
        await holdTask.value
        await unviewTask.value

        #expect(controller.isForcedViewOnly && controller.isViewOnly && accessChecker.checkCount() >= checksBefore + 2)
        if case let .active(_, inputEnabled, _) = await controller.sessionArbiter?.sessionPhase(for: sessionID) {
            #expect(inputEnabled == false)
        }
        if let nextFrame = await receiveFrameWithTimeout(on: client, timeout: .milliseconds(80)),
           nextFrame.channel == .control,
           let message = try? ControlMessage.decode(nextFrame.payload) {
            #expect(message != .setInputEnabled(true))
        }
    }

    func verifyQueuedPublishSurfaceOutcomeBlocksOnRevocation() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let (controller, client) = try await startConnectedController(accessChecker: accessChecker)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)

        await controller.publishSurfaceOutcome(.unavailable(.screenRecordingDenied), sessionID: sessionID, on: arbiter)
        _ = try await awaitMatchingControl(on: client) { message -> Bool? in
            if case let .setInputEnabled(enabled) = message, !enabled { return false }
            return nil
        }

        let queueGate = GateSignal()
        let holdTask = Task { @MainActor in
            await controller.serializeOnInputPolicyQueue {
                await queueGate.signalEnteredAndWait()
            }
        }
        await queueGate.waitUntilEntered()

        let readyInfo = try DisplaySurfaceInfo(
            displayID: 1,
            isVirtual: false,
            aspect: nil,
            width: 1920,
            height: 1080,
            scaleFactor: 2
        )
        let readyOutcome = try SurfaceOutcome(requestID: nil, surfaceRevision: 2, surface: .display(readyInfo))
        let checksBefore = accessChecker.checkCount()
        let publishTask = Task { @MainActor in
            await controller.publishSurfaceOutcome(readyOutcome, sessionID: sessionID, on: arbiter)
        }
        try await waitUntilMain { accessChecker.checkCount() > checksBefore }
        accessChecker.setTrusted(false)
        queueGate.release()
        await holdTask.value
        await publishTask.value

        #expect(controller.isForcedViewOnly && controller.isViewOnly && accessChecker.checkCount() >= checksBefore + 2)
        if case let .active(_, inputEnabled, _) = await arbiter.sessionPhase(for: sessionID) {
            #expect(inputEnabled == false)
        }
        if let nextFrame = await receiveFrameWithTimeout(on: client, timeout: .milliseconds(80)),
           nextFrame.channel == .control,
           let message = try? ControlMessage.decode(nextFrame.payload) {
            #expect(message != .setInputEnabled(true))
        }
    }

    func verifyVirtualDisplayBlockedBeforeCreate(
        controller: HostSessionController,
        client: ClientQuicTransport,
        driver: GatedVirtualDisplayDriver,
        manager: VetroDisplayManager,
        accessChecker: StubAccessibilityChecker
    ) async throws {
        await driver.setHooks(onIsAvailable: { accessChecker.setTrusted(false) })
        let reqID = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendConfigureVirtualDisplay(
            requestID: reqID,
            request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport),
            on: client
        )
        let (outcome, disabled) = try await awaitControlAndDisabled(on: client) { message -> SurfaceOutcome? in
            if case let .surfaceChanged(surface) = message, surface.requestID == reqID { return surface }
            return nil
        }
        #expect(outcome.rejection == .viewOnlyBlocked && disabled && controller.isForcedViewOnly)
        let createCalls = await driver.createCalls
        let applyCalls = await driver.applyCalls
        let hasActiveLease = await manager.hasActiveLease
        #expect(createCalls == 0 && applyCalls == 0 && !hasActiveLease)
    }

    func verifyVirtualDisplayReleasedWhenRevokedDuringCreate(
        controller: HostSessionController,
        client: ClientQuicTransport,
        driver: GatedVirtualDisplayDriver,
        manager: VetroDisplayManager,
        accessChecker: StubAccessibilityChecker
    ) async throws {
        accessChecker.setTrusted(true)
        await controller.recheckPermissions()
        await controller.setViewOnly(false)
        await driver.setHooks(onCreateDisplay: { accessChecker.setTrusted(false) })
        let reqID = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendConfigureVirtualDisplay(
            requestID: reqID,
            request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport),
            on: client
        )
        let (outcome, _) = try await awaitControlAndDisabled(on: client) { message -> SurfaceOutcome? in
            if case let .surfaceChanged(surface) = message, surface.requestID == reqID { return surface }
            return nil
        }
        #expect(outcome.rejection == .viewOnlyBlocked && controller.isForcedViewOnly)
        let createCalls = await driver.createCalls
        let releaseCalls = await driver.releaseCalls
        let hasActiveLease = await manager.hasActiveLease
        #expect(createCalls == 1 && releaseCalls == 1 && !hasActiveLease)
    }

    func verifyVirtualDisplayBlockedBeforeDisable(
        controller: HostSessionController,
        client: ClientQuicTransport,
        driver: GatedVirtualDisplayDriver,
        manager: VetroDisplayManager,
        accessChecker: StubAccessibilityChecker
    ) async throws {
        accessChecker.setTrusted(true)
        await controller.recheckPermissions()
        await controller.setViewOnly(false)
        let reqCreate = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendConfigureVirtualDisplay(
            requestID: reqCreate,
            request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport),
            on: client
        )
        _ = try await awaitMatchingControl(on: client) { message -> SurfaceOutcome? in
            if case let .surfaceChanged(surface) = message, surface.requestID == reqCreate { return surface }
            return nil
        }
        #expect(await manager.hasActiveLease)

        await driver.setHooks(onBeforeReleaseAuthorized: { accessChecker.setTrusted(false) })
        let reqDisable = UUID()
        try await sendConfigureVirtualDisplay(requestID: reqDisable, request: nil, on: client)
        let (outcome, _) = try await awaitControlAndDisabled(on: client) { message -> SurfaceOutcome? in
            if case let .surfaceChanged(surface) = message, surface.requestID == reqDisable { return surface }
            return nil
        }
        #expect(outcome.rejection == .viewOnlyBlocked && controller.isForcedViewOnly)
        let hasActiveLease = await manager.hasActiveLease
        let releaseCalls = await driver.releaseCalls
        #expect(hasActiveLease && releaseCalls == 1)
    }

    func verifyWelcomeControlWriterFallbackOnRevocation() async throws {
        let scriptedChecker = ScriptedAccessibilityChecker(trusted: true)
        let (controller, client) = try await startConnectedController(accessChecker: scriptedChecker)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)
        let info = try DisplaySurfaceInfo(
            displayID: 1,
            isVirtual: false,
            aspect: nil,
            width: 1920,
            height: 1080,
            scaleFactor: 2
        )
        let outcome = try SurfaceOutcome(requestID: nil, surfaceRevision: 2, surface: .display(info))

        scriptedChecker.revokeAfterTrueChecks(1)
        let sentEnabled = await controller.sendAuthorizedWelcomeAndSurface(
            displays: [display],
            initialOutcome: outcome,
            sessionID: sessionID,
            on: arbiter
        )
        #expect(sentEnabled == false && controller.isForcedViewOnly)
        let welcome = try await awaitMatchingControl(on: client) { message -> WelcomePayload? in
            if case let .welcome(payload) = message { return payload }
            return nil
        }
        #expect(welcome.inputEnabled == false)
    }

    func sendConfigureVirtualDisplay(
        requestID: UUID,
        request: VirtualDisplayRequest?,
        on client: ClientQuicTransport
    ) async throws {
        let payload = try ControlMessage.configureVirtualDisplay(requestID: requestID, request: request).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: payload))
    }

    func startConnectedController(
        accessChecker: any AccessibilityPermissionChecking,
        captureSource: any DisplayCaptureSource = HostSurfaceCaptureDouble(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)]
        ),
        downloadsStaging: (any DownloadsStaging)? = nil,
        virtualDisplayManager: any VirtualDisplayProviding = PhysicalDisplayOnly()
    ) async throws -> (HostSessionController, ClientQuicTransport) {
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            downloadsStaging: downloadsStaging,
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessChecker,
            accessibilityObserver: FakeAccessibilityPermissionObserver(),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            virtualDisplayManager: virtualDisplayManager,
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Race iPhone"
        )
        let welcomeEnabled = try await sendHelloAndAwaitWelcome(
            on: client,
            deviceName: "Race iPhone",
            supportsHEVC: true
        )
        #expect(welcomeEnabled)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return (controller, client)
    }

    func awaitMatchingControl<T>(
        on client: ClientQuicTransport,
        matching: (ControlMessage) -> T?
    ) async throws -> T {
        for _ in 0 ..< 16 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control, let message = try? ControlMessage.decode(frame.payload),
               let matched = matching(message) {
                return matched
            }
        }
        throw NetworkAdapterError.connectionClosed
    }

    func awaitControlAndDisabled<T>(
        on client: ClientQuicTransport,
        matching: (ControlMessage) -> T?
    ) async throws -> (T, Bool) {
        var matchedValue: T?
        var sawDisabled = false
        for _ in 0 ..< 20 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            guard frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) else { continue }
            if message == .setInputEnabled(false) { sawDisabled = true }
            if matchedValue == nil, let matched = matching(message) { matchedValue = matched }
            if let value = matchedValue, sawDisabled { return (value, true) }
        }
        if let value = matchedValue { return (value, sawDisabled) }
        throw NetworkAdapterError.connectionClosed
    }
}
