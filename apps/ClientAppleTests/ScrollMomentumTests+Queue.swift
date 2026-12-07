import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension ScrollMomentumTests {
    @Test("Cancelling momentum drops queued deltas and emits ended only when began dispatched while allowed")
    func cancellingMomentumDropsQueuedDeltasAndBalancesTerminalPhase() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.startScrollMomentum(coast, frameInterval: .milliseconds(1))
        await transport.waitUntilFirstInputPaused()
        try await waitForMomentumSteps(2, in: store)

        let trackpadView = makeTrackpad(store)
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

        let trackpadView = makeTrackpad(store)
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

        let pictureView = makePictureView(store)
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

        let trackpadView = makeTrackpad(store)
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

        let trackpadView = makeTrackpad(store)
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

        let trackpadView = makeTrackpad(store)
        let pictureView = makePictureView(store)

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
        let cancelTask = store.sendQueueTail
        store.cancelScrollMomentum()
        await cancelTask?.value

        let activePhases = await transport.sentInputEvents.compactMap { event -> ScrollPhase? in
            guard case let .scroll(_, _, true, .active(phase)) = event else {
                return nil
            }
            return phase
        }
        #expect(activePhases == [.began, .began, .ended, .cancelled])
        #expect(await transport.sentInputEvents.contains(
            .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))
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

        let trackpadView = makeTrackpad(store)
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

    @Test("Surface fallback cancels active momentum coast and sends zero frames to replacement surface")
    func surfaceFallbackCancelsMomentumAndSendsZeroFramesToReplacementSurface() async throws {
        let (store, transport) = try await makeGatedConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let coast = try #require(ScrollMomentumCoast(velocityX: 0, velocityY: 1200))

        store.startScrollMomentum(coast, frameInterval: .milliseconds(5))
        try await waitForMomentumSteps(1, in: store)

        let fallback = try DisplaySurfaceInfo(
            displayID: 2,
            isVirtual: false,
            aspect: nil,
            width: 320,
            height: 180,
            scaleFactor: 2
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: fallback, surfaceRevision: 2)
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 2, sequence: 99, isKeyframe: true)
        )
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision != 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.readyInputSurfaceRevision == 2)
        try await Task.sleep(for: .milliseconds(25))
        await store.sendQueueTail?.value

        #expect(store.scrollMomentumCoast == nil)
        let replacementInputs = await transport.sentSurfaceInputs.filter { $0.surfaceRevision == 2 }
        #expect(replacementInputs.isEmpty)
    }
}
