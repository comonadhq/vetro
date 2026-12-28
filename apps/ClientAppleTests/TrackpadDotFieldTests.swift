import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Trackpad Dot Field Interaction", .serialized, .timeLimit(.minutes(1)))
struct TrackpadDotFieldTests {
    @Test("Idle field renders zero dots and touch illuminates a smooth radial gradient [control:trackpad-dot-matrix]")
    func idleAndRadialSpotlightGradient() throws {
        var field = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        #expect(field.isAnimating == false)
        #expect(field.visibleDots().isEmpty)

        let touchPoint = CGPoint(x: 160, y: 100)
        field.touchBegan(id: .finger(1), at: touchPoint)
        #expect(field.isAnimating)
        for _ in 0 ..< 8 {
            field.step(dt: 1.0 / 60.0)
        }

        let dots = field.visibleDots()
        #expect(dots.count == 68)

        let nearDot = try #require(
            dots.min { distance($0.restPosition, touchPoint) < distance($1.restPosition, touchPoint) }
        )
        let midDot = try #require(
            dots.first {
                let d = distance($0.restPosition, touchPoint)
                return d >= 34 && d <= 48
            }
        )
        #expect(nearDot.opacity > midDot.opacity)
        #expect(nearDot.scale > midDot.scale)
        #expect(dots.allSatisfy { distance($0.restPosition, touchPoint) <= field.configuration.influenceRadius + 1 })
    }

    @Test("Only a drag cue lights a warm ring and it fades independently of a held touch")
    func dragCue() {
        var field = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        let center = CGPoint(x: 160, y: 100)
        field.touchBegan(id: .finger(1), at: center)
        field.step(dt: 0.02)
        #expect(field.visibleDots().allSatisfy { $0.pulse == 0 })
        field.triggerPulse(at: center)
        for _ in 0 ..< 7 { field.step(dt: 0.02) }
        let ring = field.visibleDots().filter { $0.pulse > 0.5 }
        #expect(!ring.isEmpty)
        #expect(ring.allSatisfy { distance($0.restPosition, center) > 30 })
        for _ in 0 ..< 10 { field.step(dt: 0.02) }
        #expect(!field.visibleDots().isEmpty)
        #expect(field.visibleDots().allSatisfy { $0.pulse == 0 })
        field.triggerPulse(at: center)
        field.isReducedMotion = true
        field.step(dt: 0.02)
        #expect(field.visibleDots().allSatisfy { $0.pulse == 0 })
    }

    @Test("Dragging pulls dots along motion, leaves a fading trail, and springs back to idle on lift")
    func dragPullTrailAndElasticReboundToIdle() throws {
        var field = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        let start = CGPoint(x: 96, y: 100)
        field.touchBegan(id: .finger(1), at: start)
        field.step(dt: 1.0 / 60.0)

        for stepIndex in 1 ... 6 {
            let x = start.x + CGFloat(stepIndex) * 14
            field.touchMoved(id: .finger(1), to: CGPoint(x: x, y: 100))
            field.step(dt: 1.0 / 60.0)
        }

        let draggedDots = field.visibleDots()
        let endPoint = CGPoint(x: 180, y: 100)
        let pulledDot = try #require(
            draggedDots.min { distance($0.restPosition, endPoint) < distance($1.restPosition, endPoint) }
        )
        let pullOffsetX = pulledDot.position.x - pulledDot.restPosition.x
        #expect(pullOffsetX > 0.8)

        let maxAllowedOffset = field.configuration.spacing * 0.5
        #expect(draggedDots.allSatisfy { distance($0.position, $0.restPosition) < maxAllowedOffset })

        let trailDot = try #require(draggedDots.first { distance($0.restPosition, start) <= 12 })
        #expect(trailDot.opacity > 0.15)

        field.touchEnded(id: .finger(1))
        for _ in 0 ..< 12 {
            field.step(dt: 1.0 / 60.0)
        }
        let postLiftDots = field.visibleDots()
        let decayedTrailDot = try #require(postLiftDots.first { $0.restPosition == trailDot.restPosition })
        #expect(decayedTrailDot.opacity < trailDot.opacity)
        let reboundingDot = try #require(
            postLiftDots.first { $0.restPosition == pulledDot.restPosition }
        )
        #expect(abs(reboundingDot.position.x - reboundingDot.restPosition.x) < abs(pullOffsetX))

        for _ in 0 ..< 90 {
            field.step(dt: 1.0 / 60.0)
        }
        #expect(field.isAnimating == false)
        #expect(field.visibleDots().isEmpty)
    }

    @Test("Two-finger scroll illuminates and pulls dots beneath both fingers")
    func twoFingerScrollIlluminatesAndPullsBothClusters() throws {
        var field = TrackpadDotField(bounds: CGSize(width: 360, height: 220))
        let leftStart = CGPoint(x: 110, y: 130)
        let rightStart = CGPoint(x: 250, y: 130)

        field.touchBegan(id: .finger(1), at: leftStart)
        field.touchBegan(id: .finger(2), at: rightStart)
        field.step(dt: 1.0 / 60.0)

        for stepIndex in 1 ... 4 {
            let offset = CGFloat(stepIndex) * 10
            field.touchMoved(id: .finger(1), to: CGPoint(x: leftStart.x, y: leftStart.y - offset))
            field.touchMoved(id: .finger(2), to: CGPoint(x: rightStart.x, y: rightStart.y - offset))
            field.step(dt: 1.0 / 60.0)
        }

        let dots = field.visibleDots()
        let leftEnd = CGPoint(x: 110, y: 90)
        let rightEnd = CGPoint(x: 250, y: 90)
        let leftDot = try #require(dots.min { distance($0.restPosition, leftEnd) < distance($1.restPosition, leftEnd) })
        let rightDot = try #require(
            dots.min { distance($0.restPosition, rightEnd) < distance($1.restPosition, rightEnd) }
        )

        #expect(distance(leftDot.restPosition, leftEnd) <= field.configuration.spacing)
        #expect(distance(rightDot.restPosition, rightEnd) <= field.configuration.spacing)
        #expect(leftDot.position.y < leftDot.restPosition.y)
        #expect(rightDot.position.y < rightDot.restPosition.y)
    }

    @Test("Tap blooms before fading, pulse expands outward, reduced motion stops pull, and preview is static")
    func tapBloomPulseReducedMotionAndStaticPreview() {
        var field = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        let center = CGPoint(x: 160, y: 100)

        field.touchBegan(id: .finger(1), at: center)
        field.touchEnded(id: .finger(1))
        field.step(dt: 1.0 / 60.0)
        #expect(!field.visibleDots().isEmpty)
        #expect(field.isAnimating)

        for _ in 0 ..< 90 {
            field.step(dt: 1.0 / 60.0)
        }
        #expect(field.visibleDots().isEmpty)

        field.triggerPulse(at: center)
        for _ in 0 ..< 10 {
            field.step(dt: 1.0 / 60.0)
        }
        let pulseDots = field.visibleDots()
        #expect(pulseDots.contains { distance($0.restPosition, center) >= 56 })

        var reducedField = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        reducedField.touchBegan(id: .finger(1), at: CGPoint(x: 100, y: 100))
        reducedField.touchMoved(id: .finger(1), to: CGPoint(x: 160, y: 100))
        reducedField.step(dt: 1.0 / 60.0)
        reducedField.isReducedMotion = true
        let reducedDots = reducedField.visibleDots()
        #expect(!reducedDots.isEmpty)
        #expect(reducedDots.allSatisfy { $0.position == $0.restPosition })

        var previewField = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        previewField.previewTouch = center
        #expect(previewField.isAnimating == false)
        #expect(previewField.visibleDots().count == 68)
        previewField.previewTouch = nil
        #expect(previewField.visibleDots().isEmpty)
    }

    @Test("TrackpadControlUIView renders preview, stops display link on idle fade and detach")
    func trackpadViewRendersPreviewAndDetachesCleanly() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let view = TrackpadControlUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        view.layoutIfNeeded()
        #expect(view.dotRenderer.visibleDotLayerCount == 0)

        view.previewTouch = UnitPoint(x: 0.5, y: 0.5)
        view.layoutIfNeeded()
        #expect(view.dotRenderer.visibleDotLayerCount == 68)
        #expect(view.dotRenderer.isAnimationRunning == false)

        view.previewTouch = nil
        view.layoutIfNeeded()
        #expect(view.dotRenderer.visibleDotLayerCount == 0)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200)) { window in
            window.addSubview(view)
            view.layoutIfNeeded()
            view.dotRenderer.touchesBegan([(.finger(1), CGPoint(x: 160, y: 100))])
            #expect(view.dotRenderer.visibleDotLayerCount == 68)
            #expect(view.dotRenderer.isAnimationRunning)

            view.dotRenderer.touchesEnded([.finger(1)])
            for _ in 0 ..< 90 where view.dotRenderer.isAnimationRunning {
                view.dotRenderer.stepFrame(dt: 1.0 / 60.0)
            }
            #expect(view.dotRenderer.isAnimationRunning == false)
            #expect(view.dotRenderer.visibleDotLayerCount == 0)

            view.dotRenderer.touchesBegan([(.finger(2), CGPoint(x: 160, y: 100))])
            #expect(view.dotRenderer.isAnimationRunning)
            view.removeFromSuperview()
            #expect(view.dotRenderer.isAnimationRunning == false)
        }
    }

    private func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    @Test("Resizing an idle fading field or enabling Reduced Motion clears stale residual animation state")
    func resizeAndReducedMotionClearStaleResidualState() {
        var resizedField = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        resizedField.previewTouch = CGPoint(x: 160, y: 100)
        resizedField.touchBegan(id: .finger(1), at: CGPoint(x: 160, y: 100))
        resizedField.touchEnded(id: .finger(1))
        #expect(resizedField.isAnimating)

        resizedField.resize(to: CGSize(width: 360, height: 200))
        #expect(resizedField.isAnimating == false)
        #expect(!resizedField.visibleDots().isEmpty)

        var displacedOnlyField = TrackpadDotField(bounds: CGSize(width: 320, height: 200))
        displacedOnlyField.touchBegan(id: .finger(1), at: CGPoint(x: 100, y: 100))
        displacedOnlyField.touchMoved(id: .finger(1), to: CGPoint(x: 100, y: 100))
        displacedOnlyField.touchMoved(id: .finger(1), to: CGPoint(x: 118, y: 100))
        displacedOnlyField.step(dt: 1.0 / 60.0)
        displacedOnlyField.touchEnded(id: .finger(1))
        for index in displacedOnlyField.dots.indices {
            displacedOnlyField.dots[index].energy = 0
        }
        #expect(displacedOnlyField.isAnimating)

        displacedOnlyField.isReducedMotion = true
        #expect(displacedOnlyField.isAnimating == false)
    }

    @Test("The trackpad stops its display link under heat or in the background and resumes with fresh touches")
    func trackpadBudget() {
        let renderer = TrackpadDotFieldRenderer(isReduceMotionEnabled: { false })
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 200)
        renderer.updateLayout(bounds: bounds, previewPoint: nil)
        renderer.updateWindowAttachment(isAttached: true)
        defer { renderer.stopDisplayLink() }
        let sample = [(TrackpadDotTouchID.finger(1), CGPoint(x: 120, y: 90))]
        for policy in [VetroOpticalPolicy(active: false), VetroOpticalPolicy(thermal: .serious)] {
            renderer.touchesBegan(sample)
            #expect(renderer.isAnimationRunning)
            renderer.apply(policy)
            renderer.touchesBegan(sample)
            #expect(!renderer.isAnimationRunning && renderer.visibleDotLayerCount == 0)
            renderer.apply(.init(lowPower: true))
            #expect(!renderer.isAnimationRunning && renderer.field.isReducedMotion)
            renderer.touchesBegan(sample)
            #expect(renderer.isAnimationRunning && renderer.preferredRate == 30)
            renderer.apply(.init())
            #expect(renderer.preferredRate == 120 && !renderer.field.isReducedMotion)
        }
    }

    @Test("Renderer clears live displacement immediately on Reduce Motion notification")
    func rendererClearsDisplacementOnReduceMotionNotification() {
        @MainActor
        final class ReduceMotionFlag {
            var isEnabled = false
        }

        let center = NotificationCenter()
        let flag = ReduceMotionFlag()
        let renderer = TrackpadDotFieldRenderer(
            isReduceMotionEnabled: { flag.isEnabled },
            notificationCenter: center
        )
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        renderer.attach(to: host)
        renderer.updateLayout(bounds: host.bounds, previewPoint: nil)
        renderer.touchesBegan([(.finger(1), CGPoint(x: 100, y: 100))])
        renderer.touchesMoved([(.finger(1), CGPoint(x: 148, y: 100))])
        renderer.stepFrame(dt: 1.0 / 60.0)
        #expect(renderer.field.visibleDots().contains { $0.position != $0.restPosition })

        flag.isEnabled = true
        center.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        let settledDots = renderer.field.visibleDots()
        #expect(!settledDots.isEmpty)
        #expect(settledDots.allSatisfy { $0.position == $0.restPosition })
    }

    @Test("Dropping one pinch contact does not inject a cross-pad drag pull on the surviving contact")
    func pinchContactDropAvoidsCrossPadDragPull() throws {
        let renderer = TrackpadDotFieldRenderer(isReduceMotionEnabled: { false })
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        renderer.attach(to: host)
        renderer.updateLayout(bounds: host.bounds, previewPoint: nil)

        let left = CGPoint(x: 80, y: 100)
        let right = CGPoint(x: 240, y: 100)
        renderer.syncPinchPoints([left, right], isBegan: true)
        renderer.stepFrame(dt: 1.0 / 60.0)

        renderer.syncPinchPoints([right], isBegan: false)
        renderer.stepFrame(dt: 1.0 / 60.0)

        let rightDot = try #require(
            renderer.field.visibleDots().min { distance($0.restPosition, right) < distance($1.restPosition, right) }
        )
        #expect(abs(rightDot.position.x - rightDot.restPosition.x) < 1.5)
    }
}
