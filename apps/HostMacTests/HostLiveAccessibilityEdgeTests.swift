import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Host Live Accessibility Boundary Edge Tests", .serialized)
@MainActor
struct HostLiveAccessibilityEdgeTests {
    @Test("First Hello submission revocation keeps Session open [control:host-live-tcc-welcome-first-hello]")
    func firstHelloSubmissionRevocationSendsDisabledWelcomeOnOpenSession() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let started = try await startEdgeHost(accessChecker: accessChecker)
        let controller = started.controller
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: started.port,
            hostPublicKey: started.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "First Hello iPhone"
        )
        try await waitUntilMain { controller.activeSessionID != nil }
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)

        let interceptedFirstWrite = Mutex(false)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            let shouldRevoke = interceptedFirstWrite.withLock { seen -> Bool in
                guard !seen else { return false }
                seen = true
                return true
            }
            if shouldRevoke {
                accessChecker.setTrusted(false)
            }
            try await proceed()
        }

        let helloPayload = try ControlMessage.hello(HelloPayload(deviceName: "First Hello iPhone", supportsHEVC: true))
            .encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloPayload))

        let (receivedWelcome, receivedSurface) = await collectWelcomeAndSurface(on: client)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        #expect(interceptedFirstWrite.withLock { $0 } == true)
        #expect(receivedWelcome?.inputEnabled == false)
        #expect(receivedSurface)
        #expect(controller.activeSessionID == sessionID)
        #expect(controller.isForcedViewOnly && controller.isViewOnly)
    }

    @Test("Trusted Host bulk overflow keeps interactive mode [control:host-live-tcc-overflow-trusted]")
    func trustedHostBulkOverflowDoesNotForceViewOnly() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-live-tcc-overflow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let staging = GatedDownloadsStaging(downloadsDirectory: downloadsDir)
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let started = try await startEdgeHost(
            accessChecker: accessChecker,
            downloadsStaging: staging
        )
        let controller = started.controller
        let offerTicket = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: started.port,
            hostPublicKey: started.hostKey.publicKey,
            preSharedKey: offerTicket.ticket.preSharedKey,
            clientName: "Trusted iPhone"
        )
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "Trusted iPhone", supportsHEVC: true))
        try await showFirstPicture(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)

        let transferID = FileTransferID(UUID())
        let body = Data(repeating: 0x33, count: 4096)
        let offer = try FileOffer(
            transferID: transferID,
            name: TransferBasename("overflow.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: body)))
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        #expect(try await awaitFileStatus(.credit(transferID, creditLimit: 4096), on: client))

        await staging.armCommitPause()
        let chunk = try FileChunk(transferID: transferID, offset: 0, bytes: body)
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.chunk(chunk).encode()))
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.complete(transferID).encode()))
        await staging.waitForCommitEntry()

        let flood = BulkFrame.cancel(FileTransferID(UUID()), .cancelledByClient)
        for _ in 0 ..< 17 {
            await controller.handleIncomingBulkFrame(flood, sessionID: sessionID, on: arbiter)
        }
        await staging.finishCommit()

        #expect(try await awaitFileStatus(.failed(transferID, .protocolViolation), on: client))
        #expect(!controller.isForcedViewOnly && !controller.isViewOnly)
    }

    @Test("File Drop gate-selection revocation forces view-only [control:host-live-tcc-file-gate-selection]")
    func fileDropGateSelectionRevocationForcesViewOnlyAndDisarmsGates() async throws {
        let scriptedChecker = ScriptedAccessibilityChecker(trusted: true)
        let started = try await startEdgeHost(accessChecker: scriptedChecker)
        let controller = started.controller
        let offerTicket = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: started.port,
            hostPublicKey: started.hostKey.publicKey,
            preSharedKey: offerTicket.ticket.preSharedKey,
            clientName: "Gate Selection iPhone"
        )
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "Gate Selection iPhone", supportsHEVC: true))
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        let sessionID = try #require(controller.activeSessionID)
        #expect(controller.care.authorityGate.captureConfirmGrant(for: sessionID) != nil)

        scriptedChecker.revokeAfterTrueChecks(1)
        let body = Data(repeating: 0x55, count: 1024)
        let offer = try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("gate-loss.bin"),
            size: FileByteCount(UInt64(body.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: body)))
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))

        var sawDisabled = false
        for _ in 0 ..< 12 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               message == .setInputEnabled(false) {
                sawDisabled = true
                break
            }
        }
        try await waitUntilMain { controller.isForcedViewOnly }
        #expect(sawDisabled && controller.isForcedViewOnly && controller.isViewOnly)
        #expect(controller.care.authorityGate.captureConfirmGrant(for: sessionID) == nil)
    }

    @Test("Manual view-only during Welcome wait sends disabled Welcome [control:host-live-tcc-welcome-manual-viewonly]")
    func manualViewOnlyDuringWelcomeWaitSendsDisabledWelcomeWithoutForcing() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let started = try await startEdgeHost(accessChecker: accessChecker)
        let controller = started.controller
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: started.port,
            hostPublicKey: started.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Manual ViewOnly iPhone"
        )
        try await waitUntilMain { controller.activeSessionID != nil }
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)

        let intercepted = Mutex(false)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            let first = intercepted.withLock { seen -> Bool in
                guard !seen else { return false }
                seen = true
                return true
            }
            if first {
                await MainActor.run { controller.isViewOnly = true }
            }
            try await proceed()
        }

        let hello = HelloPayload(deviceName: "Manual ViewOnly iPhone", supportsHEVC: true)
        let helloPayload = try ControlMessage.hello(hello).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloPayload))

        let (receivedWelcome, receivedSurface) = await collectWelcomeAndSurface(on: client)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        #expect(intercepted.withLock { $0 } == true)
        #expect(receivedWelcome?.inputEnabled == false && receivedSurface)
        #expect(controller.activeSessionID == sessionID && controller.isViewOnly && !controller.isForcedViewOnly)

        controller.isViewOnly = false
        Self.assertPolicyLockSerializesMutation(
            auth: controller.makeLiveAccessibilitySendAuthorization(),
            mirror: controller.interactivePolicyAllowedMirror
        )
    }

    @Test(
        "Host preserves Virtual Display state when disable times out unstarted [control:host-live-tcc-vd-host-timeout]"
    )
    func hostPreservesVirtualDisplayStateOnTimedOutUnstartedDisable() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [display])
        let stubProvider = TimedOutUnstartedVirtualDisplayStub(captureDouble: captureDouble)
        let started = try await startEdgeHost(
            accessChecker: accessChecker,
            captureSource: captureDouble,
            virtualDisplayManager: stubProvider
        )
        let controller = started.controller
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: started.port,
            hostPublicKey: started.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "VD Timeout iPhone"
        )
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "VD Timeout iPhone", supportsHEVC: true))
        try await waitUntilMain { controller.activeSessionWelcomeSent }

        let reqCreate = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
        let createPayload = try ControlMessage.configureVirtualDisplay(requestID: reqCreate, request: request).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: createPayload))
        _ = await awaitSurfaceOutcome(requestID: reqCreate, on: client)
        #expect(controller.surfaceState.activeVirtualRequest == request)

        let reqDisable = UUID()
        let disablePayload = try ControlMessage.configureVirtualDisplay(requestID: reqDisable, request: nil).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: disablePayload))
        let outcome = await awaitSurfaceOutcome(requestID: reqDisable, on: client)
        #expect(outcome?.rejection == .virtualDisplayUnavailable)
        #expect(controller.surfaceState.activeVirtualRequest == request)
        #expect(try await stubProvider.activeVirtualDisplayID(for: #require(controller.activeSessionID)) != nil)
    }
}

private extension HostLiveAccessibilityEdgeTests {
    struct StartedEdgeHost {
        let controller: HostSessionController
        let hostKey: NoisePrivateKey
        let port: UInt16
    }

    nonisolated static func assertPolicyLockSerializesMutation(
        auth: ControlSendAuthorization,
        mirror: InteractivePolicyMirror
    ) {
        let mutatedDuringLock = Mutex(false)
        let enteredSelection = DispatchSemaphore(value: 0)
        let finishLockCheck = DispatchSemaphore(value: 0)
        let writerThreadDone = DispatchSemaphore(value: 0)
        auth.performSelectedSubmit { allowed in
            #expect(allowed)
            DispatchQueue.global().async {
                enteredSelection.signal()
                mirror.setAllowed(false)
                mutatedDuringLock.withLock { $0 = true }
                writerThreadDone.signal()
            }
            enteredSelection.wait()
            _ = finishLockCheck.wait(timeout: .now() + .milliseconds(25))
            #expect(mutatedDuringLock.withLock { $0 } == false)
        }
        writerThreadDone.wait()
        #expect(mutatedDuringLock.withLock { $0 } == true && !mirror.isAllowed())
    }

    func startEdgeHost(
        accessChecker: any AccessibilityPermissionChecking,
        captureSource: any DisplayCaptureSource = HostSurfaceCaptureDouble(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)]
        ),
        downloadsStaging: (any DownloadsStaging)? = nil,
        virtualDisplayManager: any VirtualDisplayProviding = PhysicalDisplayOnly()
    ) async throws -> StartedEdgeHost {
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
        return StartedEdgeHost(controller: controller, hostKey: hostKey, port: port)
    }

    func awaitSurfaceOutcome(requestID: UUID, on client: ClientQuicTransport) async -> SurfaceOutcome? {
        for _ in 0 ..< 16 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               case let .surfaceChanged(outcome) = message,
               outcome.requestID == requestID {
                return outcome
            }
        }
        return nil
    }

    func collectWelcomeAndSurface(on client: ClientQuicTransport) async -> (WelcomePayload?, Bool) {
        var receivedWelcome: WelcomePayload?
        var receivedSurface = false
        for _ in 0 ..< 12 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            guard frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) else { continue }
            switch message {
            case let .welcome(payload):
                receivedWelcome = payload
            case .surfaceChanged:
                receivedSurface = true
            default:
                break
            }
            if receivedWelcome != nil, receivedSurface { break }
        }
        return (receivedWelcome, receivedSurface)
    }

    func awaitFileStatus(_ expected: FileTransferStatus, on client: ClientQuicTransport) async throws -> Bool {
        for _ in 0 ..< 12 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(1)) else { break }
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               message == .fileTransfer(expected) {
                return true
            }
        }
        return false
    }
}

private actor TimedOutUnstartedVirtualDisplayStub: VirtualDisplayProviding {
    private let captureDouble: HostSurfaceCaptureDouble
    private var ownerID: UUID?
    private var displayID: UInt32?
    private var aspect: DisplayAspect?

    init(captureDouble: HostSurfaceCaptureDouble) {
        self.captureDouble = captureDouble
    }

    func configure(ownerID: UUID, request: VirtualDisplayRequest) async -> VirtualDisplayResolution {
        let resolved = RetinaDisplayMode.resolve(request)
        self.ownerID = ownerID
        displayID = 909
        aspect = request.aspect
        var displays = await captureDouble.displays.filter { $0.id != 909 }
        displays.append(DisplayDescriptor(
            id: 909,
            name: "Vetro Display",
            width: UInt16(clamping: resolved.pointWidth),
            height: UInt16(clamping: resolved.pointHeight),
            scaleFactor: 2
        ))
        await captureDouble.setDisplays(displays)
        return .virtualDisplay(id: 909, mode: resolved)
    }

    func invalidateOwner(_: UUID) async {}

    func release(ownerID _: UUID) async -> DisplayReleaseReceipt {
        .removed
    }

    func releaseIfAuthorized(
        ownerID _: UUID,
        isAuthorized _: @escaping @Sendable () -> Bool
    ) async -> AuthorizedDisplayReleaseResult {
        .timedOutUnstarted
    }

    func releaseAll() async -> DisplayReleaseReceipt {
        .removed
    }

    func activeVirtualDisplayID(for ownerID: UUID) async -> UInt32? {
        self.ownerID == ownerID ? displayID : nil
    }

    func activeVirtualDisplayAspect(for ownerID: UUID) async -> DisplayAspect? {
        self.ownerID == ownerID ? aspect : nil
    }
}
