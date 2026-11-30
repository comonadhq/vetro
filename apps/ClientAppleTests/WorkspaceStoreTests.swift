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
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let host = UIHostingController(rootView: WorkspaceRootView(store: store))
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }

        try await waitUntilMainActor {
            Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window)?.isFirstResponder == true
        }
        let responderView = try #require(Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window))
        let trackpadView = try #require(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window))
        #expect(trackpadView.canBecomeFirstResponder == false)

        store.inputMode = .macKeyboard
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let responderAfterSwitch = try #require(
            Self.firstSubview(ofType: PhysicalKeyboardResponderView.self, in: window)
        )
        #expect(responderAfterSwitch === responderView)
        #expect(responderAfterSwitch.isFirstResponder)
        await responderAfterSwitch.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: .command, isDown: true)
        #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyA])

        store.inputMode = .trackpad
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(responderAfterSwitch.isFirstResponder)
        await responderAfterSwitch.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: [], isDown: false)
        #expect(store.keyboardForwarder.heldScancodes.isEmpty)
    }

    private static func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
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

    private func waitUntilMainActor(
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

@MainActor
@Suite("WorkspaceStore Responder Focus and Ordered Queue")
struct WorkspaceStoreResponderTests {
    @Test("Cancelled key press releases held keys without permanently pausing active responder focus")
    func cancelledKeyPressReleasesKeysWhileRetainingResponderFocus() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = UIViewController()
        let responderView = PhysicalKeyboardResponderView(store: store)
        controller.view.addSubview(responderView)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            responderView.removeFromSuperview()
            window.isHidden = true
        }

        responderView.syncFirstResponder(shouldCaptureFocus: true)
        #expect(responderView.isFirstResponder)

        await responderView.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: [], isDown: true)
        #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyA])

        responderView.pressesCancelled([], with: nil)
        try await Task.sleep(for: .milliseconds(50))

        #expect(store.keyboardForwarder.heldScancodes.isEmpty)
        #expect(responderView.isFirstResponder)
        #expect(store.isResponderFocused)
        #expect(store.keyboardForwarder.isForwardingPaused == false)

        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.active)
        responderView.syncFirstResponder(shouldCaptureFocus: true)
        try await Task.sleep(for: .milliseconds(50))

        #expect(store.isResponderFocused)
        #expect(store.keyboardForwarder.isForwardingPaused == false)

        await responderView.forwardPhysicalKey(hidUsageCode: 0x05, modifierFlags: [], isDown: true)
        #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyB])

        await store.setWorkspaceFocused(false)
        #expect(store.keyboardForwarder.isForwardingPaused)
        responderView.syncFirstResponder(shouldCaptureFocus: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.isResponderFocused)
        #expect(store.keyboardForwarder.isForwardingPaused == false)
    }
}
