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
    @Test("Vetro switches once, only for a current display in the current Session")
    func displayShortcutPolicy() async throws {
        let fixture = try await makeDisplayFocusClientFixture(inputEnabled: false)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "done") } }
        let session = store.activeSessionToken
        #expect(store.displayShortcuts.map(\.isSelected) == [true, false])
        await store.chooseDisplay(2, session: UUID())
        await store.chooseDisplay(1, session: session)
        await store.chooseDisplay(3, session: session)
        store.isSceneActive = false
        await store.chooseDisplay(2, session: session)
        #expect(store.displayFocusState.pendingRequestID == nil)
        store.isSceneActive = true
        await store.chooseDisplay(2, session: session)
        let first = try #require(store.displayFocusState.pendingRequestID)
        #expect(!store.canSwitchDisplay)
        await store.chooseDisplay(2, session: session)
        #expect(store.displayFocusState.pendingRequestID == first)
        #expect(await fixture.transport.sentSurfaceInputs.isEmpty)
    }

    @Test("Vetro distinguishes identical display names and drops unplugged displays")
    func displayNames() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "done") } }
        let displays = [1, 2].map {
            DisplayDescriptor(id: UInt32($0), name: "Studio", width: 320, height: 180, scaleFactor: 2)
        }
        store.connectionState = .connected(hostName: "Mac", displays: displays, hostInputEnabled: true)
        #expect(store.displayShortcuts.map(\.title) == ["Studio · 1", "Studio · 2"])
        store.connectionState = .connected(hostName: "Mac", displays: [fixture.primaryDisplay], hostInputEnabled: true)
        #expect(store.displayShortcuts.isEmpty)
        await store.chooseDisplay(2, session: store.activeSessionToken)
        #expect(store.displayFocusState.pendingRequestID == nil)
    }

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
        let firstTransport = try await makeSessionTransport(hostName: "Studio Mac", display: primary)
        let secondTransport = try await makeSessionTransport(hostName: "Studio Mac", display: primary)
        let store = try await makeFailoverDisplayStore(
            record: record,
            transports: [firstTransport, secondTransport]
        )
        defer { Task { await store.disconnect(reason: "test end") } }

        let fit = DisplayFit(region: CGSize(width: 1210, height: 834), isPad: true)
        store.displayFitChanged(to: fit)
        await store.setVetroDisplay(isOn: true)
        let wanted = try #require(fit.request(for: store.deviceDisplay.choice.textSize))
        let enableReq = try #require(store.displayFocusState.pendingRequestID)
        let virtualInfo = try makeDisplayInfo(id: 88, isVirtual: true, aspect: .viewport, width: 1210, height: 834)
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
            await secondTransport.displayRequests == [wanted] && store.focusedWindowInfo == nil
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
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            enableBonjour: false,
            transportFactory: { _ in initialTransport },
            connectionCheckProber: { _, _, _, _ in 5 },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForClientCondition { store.endedSession != nil }
        #expect(store.endedSession?.end == .unreadableAnswer)
        #expect(store.endedSession?.macName == "Legacy Mac")
        #expect(!store.connectionState.isConnected)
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

    @Test("Wi-Fi loss failover asks for the Vetro Display one time")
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
        let firstTransport = try await makeSessionTransport(hostName: "Studio Mac", display: primary)
        let secondTransport = try await makeSessionTransport(hostName: "Studio Mac", display: primary)
        let store = try await makeFailoverDisplayStore(
            record: record,
            transports: [firstTransport, secondTransport]
        )
        defer { Task { await store.disconnect(reason: "test end") } }

        let fit = DisplayFit(region: CGSize(width: 1210, height: 834), isPad: true)
        store.displayFitChanged(to: fit)
        await store.setVetroDisplay(isOn: true)
        let wanted = try #require(fit.request(for: store.deviceDisplay.choice.textSize))
        let enableReq = try #require(store.displayFocusState.pendingRequestID)
        let virtualInfo = try makeDisplayInfo(id: 88, isVirtual: true, aspect: .viewport, width: 1210, height: 834)
        try await enqueueSurfaceAndKeyframe(on: firstTransport, info: virtualInfo, revision: 2, requestID: enableReq)
        try await waitForClientCondition { store.isVirtualDisplayActive }

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitForClientCondition(timeout: .seconds(1)) {
            await secondTransport.displayRequests == [wanted]
        }
    }
}

private func makeSessionTransport(
    hostName: String,
    display: DisplayDescriptor
) async throws -> ScriptedDisplayFocusTransport {
    let frames = try [
        WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: hostName, displays: [display], inputEnabled: true)
            ).encode()
        )
    ] + TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display, surfaceRevision: 1)
    let transport = ScriptedDisplayFocusTransport(initialInbound: frames)
    await transport.answerWindows([11])
    return transport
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
        entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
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
        ),
        productivityConfig: ClientProductivityConfiguration(
            toolbarDefaults: UserDefaults(suiteName: "display-failover-\(record.publicKeyHex)"),
            displaySettleTime: .milliseconds(30)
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
        onAttemptingRoute: { _ in }
    )
    return await dialer.runFailoverCycle(context: context)
}
