import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Trackpad Dot Field Interaction", .serialized, .timeLimit(.minutes(1)))
struct TrackpadDotFieldTests {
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
}
