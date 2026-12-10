import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("ClientApple Display Policy, Failover Recovery, and Protocol v2 Tests")
@MainActor
struct ClientDisplayPolicyTests {
    @Test("View-Only disables Vetro Display UI while allowing passive viewing [control:vd-client-viewonly]")
    func viewOnlyGatingPermitsPassiveDisplaySwitchWithoutHID() async throws {
        let fixture = try await makeDisplayFocusClientFixture(inputEnabled: false)
        defer { Task { await fixture.store.disconnect(reason: "done") } }

        #expect(fixture.store.canMutateVirtualDisplay == false)
        await fixture.store.selectDisplay(2)
        let switchReq = try #require(fixture.store.displayFocusState.pendingRequestID)
        let info2 = try makeDisplayInfo(id: 2, width: 640, height: 360)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info2, surfaceRevision: 2, requestID: switchReq
        ))
        try await waitForClientCondition { fixture.store.activeDisplayID == 2 }
        await fixture.store.dispatchInputEvents([.pointerMove(normalizedX: 0.5, normalizedY: 0.5)])
        #expect(await fixture.transport.sentSurfaceInputs.isEmpty)
    }

    @Test("Failover restores Vetro Display fresh and ends Focus Window [control:vd-client-failover-recovery]")
    func failoverRestoresVirtualDisplayAndEndsFocusWindow() async throws {
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: [TransportRoute.localNetwork(host: "127.0.0.1", port: 9443).canonicalString],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: 1_800_000_000
        )
        let primary = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        let firstTransport = try makeSessionTransport(hostName: "Studio Mac", display: primary)
        let secondTransport = try makeSessionTransport(hostName: "Studio Mac", display: primary)
        let store = try await makeFailoverDisplayStore(
            record: record,
            transports: [firstTransport, secondTransport]
        )
        defer { Task { await store.disconnect(reason: "test end") } }

        let viewport = try ViewportPixels(width: 2400, height: 1500)
        await store.enableVirtualDisplay(aspect: .retina16by10, viewport: viewport)
        let enableReq = try #require(store.displayFocusState.pendingRequestID)
        let virtualInfo = try makeDisplayInfo(id: 88, isVirtual: true, aspect: .retina16by10, width: 3840, height: 2400)
        try await enqueueSurfaceAndKeyframe(on: firstTransport, info: virtualInfo, revision: 2, requestID: enableReq)
        try await waitForClientCondition { store.isVirtualDisplayActive }

        let windowIdentity = try WindowIdentity(windowID: 800, ownerPID: 55, catalogRevision: 2)
        let windowInfo = try WindowSurfaceInfo(
            identity: windowIdentity,
            title: "Docs",
            applicationName: "Preview",
            width: 1000,
            height: 700,
            scaleFactor: 2
        )
        let focusOutcome = try SurfaceOutcome(requestID: nil, surfaceRevision: 3, surface: .window(windowInfo))
        try await firstTransport.enqueueInbound(WireFrame(
            channel: .control, payload: ControlMessage.surfaceChanged(focusOutcome).encode()
        ))
        try await waitForClientCondition { store.focusedWindowInfo?.identity == windowIdentity }

        await firstTransport.simulateDrop()
        try await waitForClientCondition {
            let messages = await secondTransport.sentControlMessages
            return store.connectionState.isConnected
                && store.focusedWindowInfo == nil
                && messages.contains {
                    if case let .configureVirtualDisplay(_, request) = $0 {
                        return request?.aspect == .retina16by10
                    }
                    return false
                }
        }
    }

    @Test("Protocol v1 welcome and invalid control frames fail closed [control:vd-client-proto-v2]")
    func protocolV1MismatchFailsClosedAndStopsFailover() async throws {
        let v1Welcome = try makeRawV1WelcomeFrame()
        let initialTransport = ScriptedDisplayFocusTransport(initialInbound: [v1Welcome])
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Legacy Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: [
                TransportRoute.localNetwork(host: "127.0.0.1", port: 9443).canonicalString,
                studioTailnetEndpoint
            ],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: 1_800_000_000
        )
        let hostStore = PairedHostStore(backend: InMemoryClientKeychainBackend())
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            groupStore: DeviceGroupStore(backend: InMemoryClientKeychainBackend()),
            cloudflareAuthStore: CloudflareAuthStore(backend: InMemoryClientKeychainBackend()),
            videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            enableBonjour: false,
            transportFactory: { _ in initialTransport },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForClientCondition {
            !store.connectionState.isConnected
                && (store.lastErrorMessage.map { String(localized: $0).contains("protocol version 1") } ?? false)
        }
        #expect(store.failoverStatus == .idle)

        let outcome = await runFailoverDialAgainstV1Welcome(
            record: record,
            hostKey: hostKey.publicKey,
            frame: v1Welcome
        )
        if case let .incompatibleProtocolVersion(version) = outcome {
            #expect(version == 1)
        } else {
            Issue.record("Expected .incompatibleProtocolVersion(1), got \(outcome)")
        }

        let probeMismatch = await runFailoverDialAgainstV1HandshakeProbe(record: record, hostKey: hostKey.publicKey)
        if case let .incompatibleProtocolVersion(version) = probeMismatch {
            #expect(version == 1)
        } else {
            Issue.record("Expected probe .incompatibleProtocolVersion(1), got \(probeMismatch)")
        }

        let liveFixture = try await makeDisplayFocusClientFixture()
        let wrongDirection = try WireFrame(
            channel: .control, payload: ControlMessage.selectDisplay(requestID: UUID(), displayID: 2).encode()
        )
        await liveFixture.transport.enqueueInbound(wrongDirection)
        try await waitForClientCondition { !liveFixture.store.connectionState.isConnected }
        #expect(liveFixture.store.activeDisplayID == nil)
        #expect(liveFixture.store.failoverStatus == .idle)
    }

    @Test("Wi-Fi loss failover preserves confirmed Vetro Display request")
    func wifiLossFailoverPreservesVirtualDisplayRequest() async throws {
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: [
                TransportRoute.localNetwork(host: "127.0.0.1", port: 9443).canonicalString,
                studioTailnetEndpoint
            ],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: 1_800_000_000
        )
        let primary = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        let firstTransport = try makeSessionTransport(hostName: "Studio Mac", display: primary)
        let secondTransport = try makeSessionTransport(hostName: "Studio Mac", display: primary)
        let store = try await makeFailoverDisplayStore(
            record: record,
            transports: [firstTransport, secondTransport]
        )
        defer { Task { await store.disconnect(reason: "test end") } }

        let viewport = try ViewportPixels(width: 2400, height: 1500)
        await store.enableVirtualDisplay(aspect: .retina16by10, viewport: viewport)
        let enableReq = try #require(store.displayFocusState.pendingRequestID)
        let virtualInfo = try makeDisplayInfo(id: 88, isVirtual: true, aspect: .retina16by10, width: 3840, height: 2400)
        try await enqueueSurfaceAndKeyframe(on: firstTransport, info: virtualInfo, revision: 2, requestID: enableReq)
        try await waitForClientCondition { store.isVirtualDisplayActive }

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitForClientCondition(timeout: .seconds(1)) {
            let messages = await secondTransport.sentControlMessages
            return store.connectionState.isConnected && messages.contains {
                if case let .configureVirtualDisplay(_, request) = $0 {
                    return request?.aspect == .retina16by10
                }
                return false
            }
        }
    }
}

private func makeSessionTransport(
    hostName: String,
    display: DisplayDescriptor
) throws -> ScriptedDisplayFocusTransport {
    let frames = try [
        WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: hostName,
                displays: [display],
                inputEnabled: true
            ).encode()
        )
    ] + TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display, surfaceRevision: 1)
    return ScriptedDisplayFocusTransport(initialInbound: frames)
}

@MainActor
private func makeFailoverDisplayStore(
    record: PairedHostRecord,
    transports: [ScriptedDisplayFocusTransport]
) async throws -> WorkspaceStore {
    let nextIndex = Mutex<Int>(0)
    let hostStore = PairedHostStore(backend: InMemoryClientKeychainBackend())
    try await hostStore.saveHost(record)
    let store = WorkspaceStore(
        hostStore: hostStore,
        identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
        groupStore: DeviceGroupStore(backend: InMemoryClientKeychainBackend()),
        cloudflareAuthStore: CloudflareAuthStore(backend: InMemoryClientKeychainBackend()),
        videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
        enableBonjour: false,
        transportFactory: { _ in
            let index = nextIndex.withLock { current in
                let value = min(current, transports.count - 1)
                current += 1
                return value
            }
            return transports[index]
        },
        connectionCheckProber: { _, _, _, _ in 5 },
        networkPathMonitor: nil,
        failoverConfig: FailoverConfiguration(
            maxCycles: 2,
            baseBackoffSeconds: 0,
            maxBackoffSeconds: 0,
            staggerDelay: .milliseconds(1),
            sleeper: { _ in }
        )
    )
    await store.loadPairedHosts()
    try await store.connect(to: record)
    try await waitForClientCondition { store.readyInputSurfaceRevision == 1 }
    return store
}

private func runFailoverDialAgainstV1Welcome(
    record: PairedHostRecord,
    hostKey: NoisePublicKey,
    frame: WireFrame
) async -> FailoverCycleOutcome {
    let failoverTransport = ScriptedDisplayFocusTransport(initialInbound: [frame])
    let dialer = ClientRouteDialer(
        clientDeviceName: "Test iPhone",
        transportFactory: { _ in failoverTransport },
        connectionCheckProber: { _, _, _, _ in 5 },
        dualWSSCheckProber: nil,
        bonjourCheckProber: nil,
        dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        },
        hostAddressResolver: { _ in ["100.64.0.9"] },
        tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
        cloudflareAuthProvider: { _ in .none }
    )
    let context = FailoverCycleContext(
        identityKey: NoisePrivateKey(),
        record: record,
        hostKey: hostKey,
        discoveredHosts: [],
        config: FailoverConfiguration(maxCycles: 2, baseBackoffSeconds: 0, maxBackoffSeconds: 0),
        isValid: { true },
        hostAllowance: { .personal },
        onAttemptingRoute: { _ in }
    )
    return await dialer.runFailoverCycle(context: context)
}

private func runFailoverDialAgainstV1HandshakeProbe(
    record: PairedHostRecord,
    hostKey: NoisePublicKey
) async -> FailoverCycleOutcome {
    let dialer = ClientRouteDialer(
        clientDeviceName: "Test iPhone",
        transportFactory: { _ in ScriptedDisplayFocusTransport() },
        connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
            throw .protocolViolation(.unsupportedProtocolVersion(1))
        },
        dualWSSCheckProber: nil,
        bonjourCheckProber: nil,
        dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        },
        hostAddressResolver: { _ in ["100.64.0.9"] },
        tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
        cloudflareAuthProvider: { _ in .none }
    )
    let context = FailoverCycleContext(
        identityKey: NoisePrivateKey(),
        record: record,
        hostKey: hostKey,
        discoveredHosts: [],
        config: FailoverConfiguration(maxCycles: 2, baseBackoffSeconds: 0, maxBackoffSeconds: 0),
        isValid: { true },
        hostAllowance: { .personal },
        onAttemptingRoute: { _ in }
    )
    return await dialer.runFailoverCycle(context: context)
}
