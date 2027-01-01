import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("WorkspaceStore Responder Focus and Ordered Queue")
struct WorkspaceStoreResponderTests {
    @Test("Cancelled key press releases held keys without permanently pausing active responder focus")
    func cancelledKeyPressReleasesKeysWhileRetainingResponderFocus() async throws {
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
            let controller = UIViewController()
            let responderView = PhysicalKeyboardResponderView(store: store)
            controller.view.addSubview(responderView)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { responderView.removeFromSuperview() }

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

    @Test("Rapid resign and regain of first responder keeps keyboard forwarding active")
    func rapidResignAndRegainKeepsForwardingActive() async throws {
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
            let controller = UIViewController()
            let responderView = PhysicalKeyboardResponderView(store: store)
            controller.view.addSubview(responderView)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { responderView.removeFromSuperview() }

            responderView.syncFirstResponder(shouldCaptureFocus: true)
            #expect(responderView.isFirstResponder)

            await responderView.forwardPhysicalKey(hidUsageCode: 0x04, modifierFlags: [], isDown: true)
            #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyA])

            _ = responderView.resignFirstResponder()
            _ = responderView.becomeFirstResponder()
            try await Task.sleep(for: .milliseconds(50))

            #expect(responderView.isFirstResponder)
            #expect(store.isResponderFocused)
            #expect(store.keyboardForwarder.isForwardingPaused == false)
            #expect(store.keyboardForwarder.heldScancodes.isEmpty)

            await responderView.forwardPhysicalKey(hidUsageCode: 0x05, modifierFlags: [], isDown: true)
            #expect(store.keyboardForwarder.heldScancodes == [MacKeycodeMap.keyB])
        }
    }

    @Test("Ordered session send queue prevents mouse-up from overtaking an in-flight mouse-down batch")
    func orderedSendQueuePreventsMouseUpOvertakingMouseDown() async throws {
        let gatedTransport = GatedOrderTransport()
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in gatedTransport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Gated Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(record)
        await store.loadPairedHosts()

        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for gated transport welcome")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        let pressTask = Task { @MainActor in
            await store.handleIndirectPointerBegan(
                location: CGPoint(x: 100, y: 100),
                in: CGSize(width: 400, height: 200),
                buttons: [.left]
            )
        }
        await gatedTransport.waitUntilFirstInputPaused()

        let releaseTask = Task { @MainActor in
            await store.handleIndirectPointerEnded(
                location: CGPoint(x: 100, y: 100),
                in: CGSize(width: 400, height: 200),
                remainingButtons: []
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        await gatedTransport.resumeFirstInput()

        await pressTask.value
        await releaseTask.value

        let sentButtons = await gatedTransport.sentInputEvents.compactMap { event -> Bool? in
            if case let .pointerButton(.left, isDown, _, _) = event {
                return isDown
            }
            return nil
        }
        #expect(sentButtons == [true, false])
        await store.disconnect(reason: "test complete")
    }

    @Test("WorkspaceStore rejects deferred trackpad presses after blur cancels the drag")
    func blurRejectsStaleTrackpadMouseDown() async throws {
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Blur Guard Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(record)
        await store.loadPairedHosts()

        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for transport welcome")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        let surface = PointerSurface(width: 400, height: 200)
        _ = store.trackpadEngine.touchesBegan(
            [TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100))],
            at: 1.0,
            cursor: &store.cursorState
        )
        _ = store.trackpadEngine.evaluateHoldTimer(at: 1.35, cursor: &store.cursorState)
        _ = store.trackpadEngine.touchesBegan(
            [TrackpadTouchSample(id: 2, location: CGPoint(x: 160, y: 100))],
            at: 1.40,
            cursor: &store.cursorState
        )
        let dragOutput = store.trackpadEngine.touchesMoved(
            [TrackpadTouchSample(id: 2, location: CGPoint(x: 200, y: 120))],
            at: 1.45,
            surface: surface,
            cursor: &store.cursorState
        )
        #expect(store.trackpadEngine.isDragging)

        await store.setWorkspaceFocused(false)
        await store.applyTrackpadOutput(dragOutput)

        let sentButtons = await transport.sentInputEvents.compactMap { event -> Bool? in
            if case let .pointerButton(.left, isDown, _, _) = event {
                return isDown
            }
            return nil
        }
        #expect(sentButtons.isEmpty)
        await store.disconnect(reason: "test complete")
    }
}

@MainActor
@Suite("WorkspaceStore Disconnect Drain and Operation Exclusivity")
struct WorkspaceStoreConcurrencyTests {
    @Test("Disconnect drains pending blur key-ups before closing the transport")
    func disconnectDrainsPendingBlurReleasesBeforeClosing() async throws {
        let gatedTransport = GatedOrderTransport(pauseFirstInput: true)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in gatedTransport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Drain Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(record)
        await store.loadPairedHosts()

        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for gated transport welcome")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        let keyDownTask = Task { @MainActor in
            await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        }
        await gatedTransport.waitUntilFirstInputPaused()

        store.updateWorkspaceFocus(false, reason: .workspaceBlurred)
        #expect(store.keyboardForwarder.heldScancodes.isEmpty)

        let disconnectTask = Task { @MainActor in
            await store.disconnect(reason: "user disconnected")
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await gatedTransport.closed == false)

        await gatedTransport.resumeFirstInput()
        await keyDownTask.value
        await disconnectTask.value

        let sentKeyStates = await gatedTransport.sentInputEvents.compactMap { event -> Bool? in
            if case let .key(scancode, isDown, _, _) = event, scancode == MacKeycodeMap.keyA {
                return isDown
            }
            return nil
        }
        #expect(sentKeyStates == [true, false])
        #expect(await gatedTransport.closed)
    }

    @Test("WorkspaceStore rejects concurrent pairing attempts until an active attempt finishes rollback")
    func concurrentPairingIsRejectedUntilRollbackCompletes() async throws {
        let firstTransport = GatedPairingTransport(pairError: .connectionClosed)
        let secondTransport = GatedPairingTransport(pairError: nil)
        let attemptCounter = Mutex<Int>(0)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let index = attemptCounter.withLock { current -> Int in
                    current += 1
                    return current
                }
                return index == 1 ? firstTransport : secondTransport
            }
        )
        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: "Studio Mac"
        ).encodeURI()

        let firstTask = Task { @MainActor in
            do {
                _ = try await store.pairWithQRURI(uri)
                return false
            } catch {
                return true
            }
        }
        await firstTransport.waitUntilPairingPaused()

        await #expect(
            throws: ClientPairingError.transportFailed(
                "Vetro is busy with another connection. Wait until it ends, then try again."
            )
        ) {
            _ = try await store.pairWithQRURI(uri)
        }
        #expect(await secondTransport.pairCallCount == 0)

        await firstTransport.resumePairing()
        let firstFailed = await firstTask.value
        #expect(firstFailed)

        let record = try await store.pairWithQRURI(uri)
        #expect(record.hostName == "Studio Mac")
        #expect(await secondTransport.pairCallCount == 1)
    }

    @Test("WorkspaceStore admits only one pairing or connection attempt at a time")
    func pairingAndConnectionAreMutuallyExclusive() async throws {
        let pairingTransport = GatedPairingTransport(pairError: .connectionClosed)
        let connectTransport = GatedPairingTransport(pairError: nil, pauseConnect: true)
        let transportIndex = Mutex<Int>(0)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let idx = transportIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return idx == 1 ? pairingTransport : connectTransport
            }
        )
        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: "Studio Mac"
        ).encodeURI()
        let savedRecord = PairedHostRecord(
            hostName: "Saved Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(savedRecord)
        await store.loadPairedHosts()

        let pairTask = Task { @MainActor in
            _ = try? await store.pairWithQRURI(uri)
        }
        await pairingTransport.waitUntilPairingPaused()

        await #expect(throws: ClientPairingError.self) {
            try await store.connect(to: savedRecord)
        }
        #expect(await connectTransport.connectCallCount == 0)

        await pairingTransport.resumePairing()
        await pairTask.value

        let connectTask = Task { @MainActor in
            try? await store.connect(to: savedRecord)
        }
        await connectTransport.waitUntilPairingPaused()

        await #expect(throws: ClientPairingError.self) {
            _ = try await store.pairWithQRURI(uri)
        }
        await connectTransport.resumePairing()
        await connectTask.value
        await store.disconnect(reason: "test complete")
    }

    @Test("WorkspaceStore keeps connection attempt active until welcome arrives")
    func connectionStaysActiveUntilWelcomeArrives() async throws {
        let welcomeTransport = GatedPairingTransport(pairError: nil, pauseWelcome: true)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in welcomeTransport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: "Studio Mac"
        ).encodeURI()
        let savedRecord = PairedHostRecord(
            hostName: "Saved Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(savedRecord)
        await store.loadPairedHosts()

        try await store.connect(to: savedRecord)
        #expect(store.operationState == .connecting)
        await #expect(throws: ClientPairingError.self) {
            _ = try await store.pairWithQRURI(uri)
        }

        await welcomeTransport.releaseWelcome()
        let deadline = ContinuousClock.now + .seconds(2)
        while !store.connectionState.isConnected {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for welcome")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test complete")
    }
}
