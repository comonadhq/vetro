import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Trackpad Content Pinch Zoom", .serialized, .timeLimit(.minutes(1)))
struct ContentZoomPinchTests {
    @Test("Trackpad pinch emits contentZoom phases with unchanged local zoom [control:trackpad-content-pinch]")
    func trackpadPinchEmitsContentZoomWithoutChangingLocalZoom() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        #expect(trackpadView.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) == true)
        #expect(trackpadView.pinchGestureRecognizer.cancelsTouchesInView == false)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.5)
        trackpadView.handleContentPinch(state: .changed, scale: 1.0)
        trackpadView.handleContentPinch(state: .ended, scale: 1.0)
        await store.sendQueueTail?.value

        #expect(store.cursorState.zoomScale == 1.0)
        let events = await transport.sentInputEvents
        #expect(events.count == 4)
        #expect(events[0] == .contentZoom(phase: .began, magnificationDelta: 0))
        guard case let .contentZoom(.changed, spreadDelta) = events[1],
              case let .contentZoom(.changed, pinchDelta) = events[2],
              case let .contentZoom(.ended, endDelta) = events[3]
        else {
            Issue.record("Unexpected content zoom sequence: \(events)")
            return
        }
        #expect(spreadDelta > 0.35)
        #expect(pinchDelta < -0.35)
        #expect(abs(spreadDelta + pinchDelta) < 0.001)
        #expect(abs(endDelta) < 0.001)
    }

    @Test("Picture pinch updates local zoomScale and emits zero contentZoom events")
    func picturePinchUpdatesLocalZoomAndEmitsZeroContentZoom() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        captureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .ended, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        await store.sendQueueTail?.value

        #expect(abs(store.cursorState.zoomScale - 2.0) < 0.001)
        #expect(await transport.sentInputEvents.isEmpty)
    }

    @Test("View-only, blur, and Face ID privacy lock emit zero contentZoom events on trackpad pinch")
    func gatedStatesEmitZeroContentZoomEvents() async throws {
        let lockController = FaceIDLockController(
            authPort: PinchBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await makeConnectedStore(faceIDLockController: lockController)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        store.connectionState = .connected(
            hostName: "Pinch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: false
        )
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)

        store.connectionState = .connected(
            hostName: "Pinch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        await store.setWorkspaceFocused(false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)

        await store.setWorkspaceFocused(true)
        #expect(store.faceIDLockController.setLockEnabled(true))
        await store.handleScenePhaseChange(.inactive)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)
    }

    @Test("ContentZoomPinchTracker rejects invalid scales and emits cancelled cleanly")
    func trackerRejectsInvalidScalesAndCancelsCleanly() {
        var tracker = ContentZoomPinchTracker()
        #expect(tracker.handlePinch(state: .began, scale: 0).isEmpty)
        #expect(tracker.handlePinch(state: .began, scale: .nan).isEmpty)
        #expect(tracker.handlePinch(state: .changed, scale: 1.5).isEmpty)

        #expect(tracker.handlePinch(state: .began, scale: 1.0) == [.contentZoom(phase: .began, magnificationDelta: 0)])
        #expect(tracker.handlePinch(state: .changed, scale: .infinity).isEmpty)
        #expect(tracker.handlePinch(state: .cancelled, scale: 1.0) == [
            .contentZoom(phase: .cancelled, magnificationDelta: 0)
        ])
        #expect(tracker.isActive == false)
    }
}

private struct PinchBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private extension ContentZoomPinchTests {
    func makeConnectedStore(
        faceIDLockController: FaceIDLockController = FaceIDLockController(
            preferences: InMemoryClientPreferenceBackend()
        )
    ) async throws -> (WorkspaceStore, GatedOrderTransport) {
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: faceIDLockController,
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Pinch Mac",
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
                throw ProtocolError.invalidState(expected: "readyInputSurfaceRevision", actual: "nil")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return (store, transport)
    }
}
