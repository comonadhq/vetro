import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Client Scroll Phases and Momentum Coast", .serialized, .timeLimit(.minutes(1)))
struct ScrollMomentumTests {
    @Test("Fast flick emits active phases then coasts through momentum phases [control:scroll-momentum-phases]")
    func fastFlickEmitsActiveAndMomentumPhases() throws {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 300)

        let down = samplePair(100, 150, y: 100)
        let move1 = samplePair(100, 150, y: 120)
        let move2 = samplePair(100, 150, y: 150)

        _ = engine.touchesBegan(down, at: 1.00, surfaceSize: surface, cursor: &cursor)
        let began = engine.touchesMoved(move1, at: 1.02, surfaceSize: surface, cursor: &cursor)
        let changed = engine.touchesMoved(move2, at: 1.04, surfaceSize: surface, cursor: &cursor)
        let ended = engine.touchesEnded(move2, at: 1.05, surfaceSize: surface, cursor: &cursor)

        #expect(began.events == [.scroll(deltaX: 0, deltaY: 20, isPrecise: true, phase: .active(.began))])
        #expect(changed.events == [.scroll(deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.changed))])
        #expect(ended.events == [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))])

        var coast = try #require(ended.momentumCoast)
        var coastEvents: [InputEvent] = []
        while let stepEvent = coast.stepMomentum(dt: 1.0 / 60.0) {
            coastEvents.append(stepEvent)
        }
        #expect(coast.isFinished)
        #expect(coast.stepMomentum(dt: 1.0 / 60.0) == nil)
        #expect(coastEvents.count >= 3)

        guard case let .scroll(_, firstDy, true, .momentum(.began)) = coastEvents.first else {
            Issue.record("Expected momentum began first, got \(String(describing: coastEvents.first))")
            return
        }
        #expect(firstDy > 0)

        let middle = coastEvents.dropFirst().dropLast()
        #expect(!middle.isEmpty)
        var previousDy = firstDy
        for event in middle {
            guard case let .scroll(_, dy, true, .momentum(.changed)) = event else {
                Issue.record("Expected momentum changed, got \(event)")
                return
            }
            #expect(dy > 0)
            #expect(dy <= previousDy)
            previousDy = dy
        }
        #expect(coastEvents.last == .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended)))
    }

    @Test("Direct picture two-finger scroll emits phases and slow or paused lifts emit zero momentum")
    func pictureScrollPhasesAndZeroMomentumOnSlowOrPausedLift() {
        var engine = DirectPictureTouchEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.1, y: 0.1))
        let container = CGSize(width: 320, height: 180)
        let video = CGSize(width: 1600, height: 900)

        let down = samplePair(140, 180, y: 90)
        let move1 = samplePair(140, 180, y: 110)
        let move2 = samplePair(140, 180, y: 140)

        _ = engine.touchesBegan(down, at: 2.00, containerSize: container, cursor: &cursor)
        let began = engine.touchesMoved(move1, at: 2.02, containerSize: container, videoSize: video, cursor: &cursor)
        let changed = engine.touchesMoved(move2, at: 2.04, containerSize: container, videoSize: video, cursor: &cursor)
        let fastLift = engine.touchesEnded(move2, at: 2.05, containerSize: container, videoSize: video, cursor: &cursor)

        #expect(began.events.count == 2)
        #expect(began.events.last == .scroll(deltaX: 0, deltaY: 20, isPrecise: true, phase: .active(.began)))
        #expect(changed.events == [.scroll(deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.changed))])
        #expect(fastLift.events == [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))])
        #expect(fastLift.momentumCoast != nil)

        _ = engine.touchesBegan(down, at: 3.00, containerSize: container, cursor: &cursor)
        _ = engine.touchesMoved(move1, at: 3.40, containerSize: container, videoSize: video, cursor: &cursor)
        let slowMove = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 140, y: 112)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 180, y: 112))
        ]
        _ = engine.touchesMoved(slowMove, at: 3.70, containerSize: container, videoSize: video, cursor: &cursor)
        let slowLift = engine.touchesEnded(
            slowMove,
            at: 3.71,
            containerSize: container,
            videoSize: video,
            cursor: &cursor
        )
        #expect(slowLift.events == [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))])
        #expect(slowLift.momentumCoast == nil)

        _ = engine.touchesBegan(down, at: 4.00, containerSize: container, cursor: &cursor)
        _ = engine.touchesMoved(move2, at: 4.02, containerSize: container, videoSize: video, cursor: &cursor)
        let pausedLift = engine.touchesEnded(
            move2,
            at: 4.20,
            containerSize: container,
            videoSize: video,
            cursor: &cursor
        )
        #expect(pausedLift.events == [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))])
        #expect(pausedLift.momentumCoast == nil)
    }

    @Test("Blur, view-only, Face ID lock, and new touch cancel scroll momentum immediately")
    func safetyTransitionsAndNewTouchCancelMomentumImmediately() async throws {
        let lockController = FaceIDLockController(
            authPort: MomentumBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(faceIDLockController: lockController)
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.scrollMomentumCoast = coast
        let firstStep = store.stepActiveScrollMomentum(dt: 1.0 / 60.0)
        guard case .scroll(_, _, true, .momentum(.began)) = firstStep else {
            Issue.record("Expected momentum began step, got \(String(describing: firstStep))")
            return
        }

        await store.setWorkspaceFocused(false)
        #expect(store.scrollMomentumCoast == nil)
        #expect(store.stepActiveScrollMomentum(dt: 1.0 / 60.0) == nil)
        await store.setWorkspaceFocused(true)

        store.scrollMomentumCoast = coast
        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        trackpadView.touchesBegan([MomentumDirectTouch(location: CGPoint(x: 100, y: 90))], with: nil)
        #expect(store.scrollMomentumCoast == nil)

        store.scrollMomentumCoast = coast
        let pictureView = IndirectPointerCaptureUIView(store: store)
        pictureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        pictureView.touchesBegan([MomentumDirectTouch(location: CGPoint(x: 100, y: 90))], with: nil)
        #expect(store.scrollMomentumCoast == nil)

        store.scrollMomentumCoast = coast
        store.connectionState = .connected(
            hostName: "Momentum Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: false
        )
        await store.releaseHeldInputsForHostViewOnly()
        #expect(store.scrollMomentumCoast == nil)
        #expect(store.stepActiveScrollMomentum(dt: 1.0 / 60.0) == nil)

        store.connectionState = .connected(
            hostName: "Momentum Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        store.scrollMomentumCoast = coast
        #expect(store.faceIDLockController.setLockEnabled(true))
        await store.handleScenePhaseChange(.inactive)
        #expect(store.scrollMomentumCoast == nil)
        #expect(store.stepActiveScrollMomentum(dt: 1.0 / 60.0) == nil)
    }
}

extension ScrollMomentumTests {
    @Test("Cancelling momentum drops queued deltas and emits ended only when began dispatched while allowed")
    func cancellingMomentumDropsQueuedDeltasAndBalancesTerminalPhase() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.startScrollMomentum(coast, frameInterval: .milliseconds(1))
        await transport.waitUntilFirstInputPaused()
        try await waitForMomentumSteps(2, in: store)

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        trackpadView.touchesBegan([MomentumDirectTouch(location: CGPoint(x: 100, y: 90))], with: nil)

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        #expect(sent.count == 2)
        guard case .scroll(_, _, true, .momentum(.began)) = sent.first else {
            Issue.record("Expected momentum began first, got \(sent)")
            return
        }
        #expect(sent.last == .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended)))
    }

    @Test("Cancelling momentum before begin dispatches or on blur emits zero extra momentum frames")
    func cancellingBeforeBeginOrOnBlurEmitsZeroExtraMomentum() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.enqueueInputEvents([.pointerMove(normalizedX: 0.5, normalizedY: 0.5)])
        await transport.waitUntilFirstInputPaused()

        store.startScrollMomentum(coast, frameInterval: .milliseconds(1))
        try await waitForMomentumSteps(1, in: store)
        store.cancelScrollMomentum(emitEndedIfDispatched: true)

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents == [.pointerMove(normalizedX: 0.5, normalizedY: 0.5)])

        let (blurStore, blurTransport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await blurStore.disconnect(reason: "test complete") } }
        blurStore.startScrollMomentum(coast, frameInterval: .milliseconds(1))
        await blurTransport.waitUntilFirstInputPaused()
        try await waitForMomentumSteps(2, in: blurStore)
        await blurStore.setWorkspaceFocused(false)
        await blurTransport.resumeFirstInput()
        await blurStore.sendQueueTail?.value

        let blurSent = await blurTransport.sentInputEvents
        #expect(blurSent.count == 1)
        guard case .scroll(_, _, true, .momentum(.began)) = blurSent.first else {
            Issue.record("Expected only the already-dispatched began frame on blur, got \(blurSent)")
            return
        }
    }

    @Test("UIKit cancel or pinch takeover emits active scroll cancelled when input stays allowed")
    func activeScrollCancelEmitsCancelledPhaseWhenInputAllowed() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let f1 = MomentumDirectTouch(location: CGPoint(x: 100, y: 90))
        let f2 = MomentumDirectTouch(location: CGPoint(x: 150, y: 90))
        trackpadView.touchesBegan([f1, f2], with: nil)
        f1.location = CGPoint(x: 100, y: 120)
        f2.location = CGPoint(x: 150, y: 120)
        trackpadView.touchesMoved([f1, f2], with: nil)
        trackpadView.touchesCancelled([f1, f2], with: nil)
        await store.sendQueueTail?.value

        let afterTrackpadCancel = await transport.sentInputEvents
        #expect(afterTrackpadCancel == [
            .scroll(deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.began)),
            .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))
        ])

        let p1 = MomentumDirectTouch(location: CGPoint(x: 100, y: 90))
        let p2 = MomentumDirectTouch(location: CGPoint(x: 150, y: 90))
        trackpadView.touchesBegan([p1, p2], with: nil)
        p1.location = CGPoint(x: 100, y: 120)
        p2.location = CGPoint(x: 150, y: 120)
        trackpadView.touchesMoved([p1, p2], with: nil)
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        await store.sendQueueTail?.value

        let sentAfterPinch = await transport.sentInputEvents
        let afterPinchTakeover = Array(sentAfterPinch.dropFirst(afterTrackpadCancel.count))
        #expect(afterPinchTakeover == [
            .scroll(deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.began)),
            .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled)),
            .contentZoom(phase: .began, magnificationDelta: 0)
        ])

        let pictureView = IndirectPointerCaptureUIView(store: store)
        pictureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let baselineCount = sentAfterPinch.count
        let d1 = MomentumDirectTouch(location: CGPoint(x: 140, y: 90))
        let d2 = MomentumDirectTouch(location: CGPoint(x: 180, y: 90))
        pictureView.touchesBegan([d1, d2], with: nil)
        d1.location = CGPoint(x: 140, y: 120)
        d2.location = CGPoint(x: 180, y: 120)
        pictureView.touchesMoved([d1, d2], with: nil)
        pictureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 120), touchCount: 2)
        await store.sendQueueTail?.value

        let sentAfterPicture = await transport.sentInputEvents
        let afterPicturePinch = Array(sentAfterPicture.dropFirst(baselineCount))
        #expect(afterPicturePinch.last == .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled)))
    }

    @Test("Blur during active scroll suppresses active scroll cancelled phase")
    func blurDuringActiveScrollSuppressesCancelledPhase() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let b1 = MomentumDirectTouch(location: CGPoint(x: 100, y: 90))
        let b2 = MomentumDirectTouch(location: CGPoint(x: 150, y: 90))
        trackpadView.touchesBegan([b1, b2], with: nil)
        b1.location = CGPoint(x: 100, y: 120)
        b2.location = CGPoint(x: 150, y: 120)
        trackpadView.touchesMoved([b1, b2], with: nil)
        await store.sendQueueTail?.value
        await store.setWorkspaceFocused(false)
        trackpadView.touchesCancelled([b1, b2], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents == [
            .scroll(deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.began))
        ])
    }

    @Test("Queued momentum ended drops if workspace blurs and refocuses before transport resumes")
    func queuedMomentumEndedDropsAcrossBlurAndRefocus() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.startScrollMomentum(coast, frameInterval: .milliseconds(1))
        await transport.waitUntilFirstInputPaused()

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        trackpadView.touchesBegan([MomentumDirectTouch(location: CGPoint(x: 100, y: 90))], with: nil)
        await store.setWorkspaceFocused(false)
        await store.setWorkspaceFocused(true)

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        #expect(sent.count == 1)
        guard case .scroll(_, _, true, .momentum(.began)) = sent.first else {
            Issue.record("Expected only began frame after blur/refocus, got \(sent)")
            return
        }
    }

    @Test("Ending one scroll does not suppress active cancel for a concurrent scroll on the other surface")
    func endingOneScrollPreservesActiveCancelForConcurrentOtherSurfaceScroll() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let pictureView = IndirectPointerCaptureUIView(store: store)
        pictureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let t1 = MomentumDirectTouch(location: CGPoint(x: 100, y: 90))
        let t2 = MomentumDirectTouch(location: CGPoint(x: 150, y: 90))
        trackpadView.touchesBegan([t1, t2], with: nil)
        t1.location = CGPoint(x: 100, y: 120)
        t2.location = CGPoint(x: 150, y: 120)
        trackpadView.touchesMoved([t1, t2], with: nil)

        let p1 = MomentumDirectTouch(location: CGPoint(x: 140, y: 90))
        let p2 = MomentumDirectTouch(location: CGPoint(x: 180, y: 90))
        pictureView.touchesBegan([p1, p2], with: nil)
        p1.location = CGPoint(x: 140, y: 120)
        p2.location = CGPoint(x: 180, y: 120)
        pictureView.touchesMoved([p1, p2], with: nil)

        trackpadView.touchesEnded([t1, t2], with: nil)
        pictureView.touchesCancelled([p1, p2], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents.last == .scroll(
            deltaX: 0,
            deltaY: 0,
            isPrecise: true,
            phase: .active(.cancelled)
        ))
    }

    @Test("Second flick before queue drain preserves queued momentum ended from interrupted coast")
    func secondFlickPreservesQueuedMomentumEndedFromInterruptedCoast() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast1 = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))
        let coast2 = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 900))

        store.startScrollMomentum(coast1, frameInterval: .milliseconds(1))
        await transport.waitUntilFirstInputPaused()

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        trackpadView.touchesBegan([MomentumDirectTouch(location: CGPoint(x: 100, y: 90))], with: nil)
        store.startScrollMomentum(coast2, frameInterval: .milliseconds(1))
        try await waitForMomentumSteps(1, in: store)
        store.scrollMomentumTask?.cancel()

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let phases = await transport.sentInputEvents.compactMap { event -> ScrollGesturePhase? in
            guard case let .scroll(_, _, _, phase) = event else {
                return nil
            }
            return phase
        }
        #expect(phases.prefix(3) == [.momentum(.began), .momentum(.ended), .momentum(.began)])
    }
}

private final class MomentumDirectTouch: UITouch {
    var location: CGPoint

    init(location: CGPoint) {
        self.location = location
        super.init()
    }

    override var type: UITouch.TouchType {
        .direct
    }

    override func location(in _: UIView?) -> CGPoint {
        location
    }
}

private struct MomentumBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private extension ScrollMomentumTests {
    func samplePair(_ x1: CGFloat, _ x2: CGFloat, y: CGFloat) -> [TrackpadTouchSample] {
        [
            TrackpadTouchSample(id: 1, location: CGPoint(x: x1, y: y)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: x2, y: y))
        ]
    }

    func waitForMomentumSteps(_ count: Int, in store: WorkspaceStore) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while (store.scrollMomentumCoast?.emittedSteps ?? 0) < count {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for \(count) momentum step(s) to queue")
                break
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func makeConnectedStore(
        faceIDLockController: FaceIDLockController = FaceIDLockController(
            preferences: InMemoryClientPreferenceBackend()
        )
    ) -> WorkspaceStore {
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: InMemoryClientKeychainBackend()),
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: faceIDLockController,
            enableBonjour: false
        )
        store.connectionState = .connected(
            hostName: "Momentum Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        return store
    }

    func makeGatedConnectedStore(pauseFirstInput: Bool) async throws -> (WorkspaceStore, GatedOrderTransport) {
        let transport = GatedOrderTransport(pauseFirstInput: pauseFirstInput)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Momentum Mac",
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
