import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("WorkspaceStore End-to-End Loopback and Blur Safety", .timeLimit(.minutes(1)))
struct WorkspaceStoreTests {
    private final class LoopbackFixture: Sendable {
        let server: HostQuicServer
        let pairingURI: String
        let receivedActions = Mutex<[SessionAction]>([])
        let latestSessionID = Mutex<UUID?>(nil)

        init(server: HostQuicServer, pairingURI: String) {
            self.server = server
            self.pairingURI = pairingURI
        }
    }

    @Test("WorkspaceStore pairs, connects over loopback QUIC, and sends synthetic key-up on blur")
    func loopbackSessionPairsConnectsAndReleasesKeysOnBlur() async throws {
        let fixture = try await startLoopbackHost()
        defer {
            Task { await fixture.server.stop() }
        }

        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )

        let paired = try await store.pairWithQRURI(fixture.pairingURI)
        #expect(paired.hostName == "Alex Mac")
        #expect(store.pairedHosts.count == 1)

        try await store.connect(to: paired)
        try await waitUntilMainActor { store.connectionState.isConnected }

        if case let .connected(hostName, displays, inputEnabled) = store.connectionState {
            #expect(hostName == "Alex Mac")
            #expect(displays.count == 1)
            #expect(inputEnabled == true)
        } else {
            Issue.record("Expected connected workspace state")
        }

        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [.shift])
        try await waitUntilMainActor {
            fixture.receivedActions.withLock {
                $0.contains(.acceptInput(.key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: [.shift])))
            }
        }

        await store.setWorkspaceFocused(false)
        #expect(store.keyboardForwarder.isForwardingPaused)
        #expect(store.keyboardForwarder.heldScancodes.isEmpty)
        try await waitUntilMainActor {
            fixture.receivedActions.withLock {
                $0.contains(.acceptInput(.key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])))
            }
        }

        await store.disconnect(reason: "test complete")
        #expect(store.connectionState == .disconnected)
    }

    @Test("WorkspaceStore requests keyframe on display failure and preserves blur pause across host view-only")
    func loopbackDisplayFailureAndViewOnlyPreservesBlurState() async throws {
        let fixture = try await startLoopbackHost()
        defer {
            Task { await fixture.server.stop() }
        }

        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )

        let paired = try await store.pairWithQRURI(fixture.pairingURI)
        try await store.connect(to: paired)
        try await waitUntilMainActor { store.connectionState.isConnected }

        store.videoRenderer.handleDisplayLayerFailure()
        try await waitUntilMainActor {
            fixture.receivedActions.withLock { $0.contains(.acceptControl(.requestKeyframe)) }
        }

        await store.setWorkspaceFocused(false)
        #expect(store.keyboardForwarder.isForwardingPaused)

        if let sessionID = fixture.latestSessionID.withLock({ $0 }),
           let payload = try? ControlMessage.setInputEnabled(false).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try await fixture.server.sendFrame(frame, forSession: sessionID)
        }

        try await waitUntilMainActor { store.connectionState.isHostInputEnabled == false }
        #expect(store.keyboardForwarder.isForwardingPaused)

        await store.disconnect(reason: "test complete")
        #expect(store.connectionState == .disconnected)
    }

    @Test("Scene activation while disconnected does not emit spurious keyframe requests")
    func disconnectedSceneActivationDoesNotRequestKeyframe() async {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )

        await store.handleScenePhaseChange(.active)
        #expect(store.videoRenderer.keyframeRequestCount == 0)
    }

    @Test("Scene reactivation resumes keyboard forwarding unless a modal stays open")
    func sceneReactivationResumesForwardingWhileRespectingModals() async throws {
        let fixture = try await startLoopbackHost()
        defer {
            Task { await fixture.server.stop() }
        }

        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )

        let paired = try await store.pairWithQRURI(fixture.pairingURI)
        try await store.connect(to: paired)
        try await waitUntilMainActor { store.connectionState.isConnected }

        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await store.handleScenePhaseChange(.inactive)
        #expect(store.keyboardForwarder.isForwardingPaused)
        #expect(store.keyboardForwarder.heldScancodes.isEmpty)

        await store.handleScenePhaseChange(.active)
        #expect(store.keyboardForwarder.isForwardingPaused == false)

        await store.setModalPresented(true)
        #expect(store.keyboardForwarder.isForwardingPaused)
        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.active)
        #expect(store.keyboardForwarder.isForwardingPaused)

        await store.setModalPresented(false)
        #expect(store.keyboardForwarder.isForwardingPaused == false)

        await store.disconnect(reason: "test complete")
    }

    @Test("Physical keyboard responder stays active when switching between trackpad and on-screen keyboard")
    func physicalKeyboardResponderPersistsAcrossInputModeToggle() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window)?.isFirstResponder == true
            }
            let responderView = try #require(Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window))
            let pointerView = try #require(Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window))
            let trackpadView = try #require(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window))
            #expect(trackpadView.canBecomeFirstResponder == false)

            store.inputMode = .macKeyboard
            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) == nil
            }
            let responderAfterSwitch = try #require(
                Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window)
            )
            let pointerAfterSwitch = try #require(
                Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window)
            )
            #expect(responderAfterSwitch === responderView)
            #expect(pointerAfterSwitch === pointerView)
            let pointerScroll = try #require(
                pointerAfterSwitch.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first
            )
            #expect(pointerScroll.allowedScrollTypesMask == .all)
            #expect(pointerScroll.allowedTouchTypes.isEmpty)
            #expect(responderAfterSwitch.isFirstResponder)
            await responderAfterSwitch.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: .command, isDown: true)
            #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyA])

            store.inputMode = .trackpad
            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) != nil
            }
            #expect(responderAfterSwitch.isFirstResponder)
            await responderAfterSwitch.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: [], isDown: false)
            #expect(store.keyboardForwarder.heldScancodes.isEmpty)
        }
    }

    @Test("WorkspaceStore forwards indirect mouse button transitions and releases held buttons on blur")
    func indirectMouseButtonsForwardAndReleaseOnBlur() async throws {
        let fixture = try await startLoopbackHost()
        defer {
            Task { await fixture.server.stop() }
        }

        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )

        let paired = try await store.pairWithQRURI(fixture.pairingURI)
        try await store.connect(to: paired)
        try await waitUntilMainActor { store.connectionState.isConnected }

        await store.handleIndirectPointerBegan(
            location: CGPoint(x: 100, y: 100),
            in: CGSize(width: 400, height: 200),
            buttons: [.right]
        )
        #expect(store.physicalPointerTracker.heldButtons == [.right])
        try await waitUntilMainActor {
            fixture.receivedActions.withLock {
                $0.contains(.acceptInput(.pointerButton(
                    button: .right,
                    isDown: true,
                    normalizedX: 0.25,
                    normalizedY: 0.5
                )))
            }
        }

        await store.setWorkspaceFocused(false)
        #expect(store.physicalPointerTracker.heldButtons.isEmpty)
        try await waitUntilMainActor {
            fixture.receivedActions.withLock {
                $0.contains(.acceptInput(.pointerButton(
                    button: .right,
                    isDown: false,
                    normalizedX: 0.25,
                    normalizedY: 0.5
                )))
            }
        }

        await store.disconnect(reason: "test complete")
    }

    @Test("Queued trackpad mouse-up releases a dispatched drag across downgrade while unsent presses drop")
    func queuedTrackpadMouseUpReleasesDispatchedDragAcrossDowngrade() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let gatedTransport = GatedOrderTransport(pauseFirstInput: true)
        let (store, secondHost) = try await makeTwoHostPersonalWorkspace(
            billingClient: billingClient,
            transport: gatedTransport
        )
        try await store.connect(to: secondHost)
        try await waitUntilMainActor { store.connectionState.isConnected }

        let dragDown = TrackpadGestureOutput(
            events: [.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)],
            haptic: nil
        )
        let dragUp = TrackpadGestureOutput(
            events: [.pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)],
            haptic: .dragEnded
        )
        let extraRight = TrackpadGestureOutput(
            events: [
                .pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
            ],
            haptic: nil
        )

        let downTask = store.enqueueTrackpadOutput(dragDown)
        await gatedTransport.waitUntilFirstInputPaused()
        let upTask = store.enqueueTrackpadOutput(dragUp)
        let extraTask = store.enqueueTrackpadOutput(extraRight)

        billingClient.setVerifiedProductIDs([])
        let downgradeTask = Task { @MainActor in await store.refreshEntitlement() }
        try await waitUntilMainActor { store.activeHostAccessLevel == .readOnlyDueToTierLimit }

        await gatedTransport.resumeFirstInput()
        await downTask?.value
        await upTask?.value
        await extraTask?.value
        await downgradeTask.value

        #expect(
            await gatedTransport.sentInputEvents == [
                .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
            ]
        )
        await store.disconnect(reason: "test complete")
    }
}

extension WorkspaceStoreTests {
    @Test("Removing a Mac while connecting aborts activation and missing paired records deny input")
    func removingHostWhileConnectingAbortsAndMissingPairingDeniesInput() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let gatedTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: true)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in gatedTransport }
        )
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        await store.loadPairedHosts()

        let connectTask = Task { @MainActor in
            try? await store.connect(to: record)
        }
        await gatedTransport.waitUntilPairingPaused()

        try await hostStore.removeHost(publicKeyHex: record.publicKeyHex)
        await gatedTransport.resumePairing()
        await connectTask.value

        #expect(store.connectionState == .disconnected)
        #expect(store.activeTransport == nil)
        #expect(store.activeConnectedHostPublicKeyHex == nil)
        #expect(store.operationState == .idle)
        #expect(await gatedTransport.closed)

        let pendingWelcomeTransport = GatedPairingTransport(pairError: nil, pauseConnect: false, pauseWelcome: true)
        let pendingStore = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in pendingWelcomeTransport }
        )
        try await hostStore.saveHost(record)
        await pendingStore.loadPairedHosts()
        try await pendingStore.connect(to: record)
        #expect(pendingStore.connectionState == .connecting(hostName: "Studio Mac"))
        await pendingStore.removeHost(record)
        #expect(pendingStore.connectionState == .disconnected)
        #expect(pendingStore.activeTransport == nil)
        #expect(pendingStore.activeConnectedHostPublicKeyHex == nil)
        #expect(pendingStore.operationState == .idle)
        #expect(await pendingWelcomeTransport.closed)

        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.activeConnectedHostPublicKeyHex = record.publicKeyHex
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        #expect(store.isEffectiveInputEnabled == false)
    }
}

private extension WorkspaceStoreTests {
    static func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
        if let match = root as? T {
            return match
        }
        for child in root.subviews {
            if let match = firstSubview(ofType: type, in: child) {
                return match
            }
        }
        return nil
    }

    func makeTwoHostPersonalWorkspace(
        billingClient: CountingStoreKitClient,
        transport: any ClientTransportSession
    ) async throws -> (WorkspaceStore, PairedHostRecord) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: billingClient
            ),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let firstHost = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        let secondHost = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54322"],
            pairedAtUnixSeconds: 200,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        await store.loadPairedHosts()
        await store.refreshEntitlement()
        return (store, secondHost)
    }

    private func startLoopbackHost() async throws -> LoopbackFixture {
        let hostKey = NoisePrivateKey()
        let hostServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            configuration: HostQuicConfiguration(hostName: "Alex Mac", defaultInputEnabled: true)
        )
        let port = try await hostServer.listen()
        let ticket = await hostServer.beginPairing(mode: .qrCode)
        let uri = try PairingPayload(
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: [TransportRoute.localNetwork(host: "127.0.0.1", port: port).canonicalString],
            hostName: "Alex Mac"
        ).encodeURI()
        let fixture = LoopbackFixture(server: hostServer, pairingURI: uri)
        await hostServer.setFrameHandler { sessionID, action, server in
            fixture.latestSessionID.withLock { $0 = sessionID }
            fixture.receivedActions.withLock { $0.append(action) }
            guard case .acceptControl(.hello) = action else {
                return
            }
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 320, height: 180, scaleFactor: 2)
            if let payload = try? ControlMessage.welcome(
                   protocolVersion: ControlMessage.currentProtocolVersion,
                   hostName: "Alex Mac",
                   displays: [display],
                   inputEnabled: true
               ).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await server.sendFrame(frame, forSession: sessionID)
            }
        }
        return fixture
    }

    func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for WorkspaceStore condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
