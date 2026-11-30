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

    @Test("Rapid resign and regain of first responder keeps keyboard forwarding active")
    func rapidResignAndRegainKeepsForwardingActive() async throws {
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

    @Test("Ordered session send queue prevents mouse-up from overtaking an in-flight mouse-down batch")
    func orderedSendQueuePreventsMouseUpOvertakingMouseDown() async throws {
        let gatedTransport = GatedOrderTransport()
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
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

        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while !store.connectionState.isConnected {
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

        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while !store.connectionState.isConnected {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for transport welcome")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        let surface = CGSize(width: 400, height: 200)
        _ = store.trackpadEngine.touchesBegan(
            [TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100))],
            at: 1.0,
            surfaceSize: surface,
            cursor: &store.cursorState
        )
        _ = store.trackpadEngine.evaluateHoldTimer(at: 1.35, cursor: &store.cursorState)
        _ = store.trackpadEngine.touchesBegan(
            [TrackpadTouchSample(id: 2, location: CGPoint(x: 160, y: 100))],
            at: 1.40,
            surfaceSize: surface,
            cursor: &store.cursorState
        )
        let dragOutput = store.trackpadEngine.touchesMoved(
            [TrackpadTouchSample(id: 2, location: CGPoint(x: 200, y: 120))],
            at: 1.45,
            surfaceSize: surface,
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
        #expect(sentButtons == [false])
        await store.disconnect(reason: "test complete")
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
            throws: ClientPairingError.transportFailed("Another pairing attempt is already in progress.")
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
}

private actor GatedPairingTransport: ClientTransportSession {
    private(set) var pairCallCount = 0
    private let pairError: NetworkAdapterError?
    private var paused = false
    private var pauseWaiter: CheckedContinuation<Void, Never>?
    private var resumeGate: CheckedContinuation<Void, Never>?

    init(pairError: NetworkAdapterError?) {
        self.pairError = pairError
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        pairCallCount += 1
        if pairError != nil {
            paused = true
            pauseWaiter?.resume()
            pauseWaiter = nil
            await withCheckedContinuation { continuation in
                resumeGate = continuation
            }
            if let pairError {
                throw pairError
            }
        }
        return "333-444"
    }

    func waitUntilPairingPaused() async {
        if paused {
            return
        }
        await withCheckedContinuation { continuation in
            pauseWaiter = continuation
        }
    }

    func resumePairing() {
        resumeGate?.resume()
        resumeGate = nil
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "333-444"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "333-444"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {}
}

private actor GatedOrderTransport: ClientTransportSession {
    private(set) var sentInputEvents: [InputEvent] = []
    private let shouldPauseFirstInput: Bool
    private var welcomeDelivered = false
    private var pausedFirstInput = false
    private var firstInputPauseWaiter: CheckedContinuation<Void, Never>?
    private var firstInputResumeGate: CheckedContinuation<Void, Never>?
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?

    init(pauseFirstInput: Bool = true) {
        shouldPauseFirstInput = pauseFirstInput
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard frame.channel == .input, let event = try? InputEvent.decode(frame.payload) else {
            return
        }
        sentInputEvents.append(event)
        if shouldPauseFirstInput, !pausedFirstInput {
            pausedFirstInput = true
            firstInputPauseWaiter?.resume()
            firstInputPauseWaiter = nil
            await withCheckedContinuation { continuation in
                firstInputResumeGate = continuation
            }
        }
    }

    func waitUntilFirstInputPaused() async {
        if pausedFirstInput {
            return
        }
        await withCheckedContinuation { continuation in
            firstInputPauseWaiter = continuation
        }
    }

    func resumeFirstInput() {
        firstInputResumeGate?.resume()
        firstInputResumeGate = nil
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !welcomeDelivered {
            welcomeDelivered = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
            let payload = (try? ControlMessage.welcome(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Gated Mac",
                displays: [display],
                inputEnabled: true
            ).encode()) ?? Data()
            if let frame = try? WireFrame(channel: .control, payload: payload) {
                return frame
            }
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveContinuation = continuation
            }
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        resumeFirstInput()
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }
}
