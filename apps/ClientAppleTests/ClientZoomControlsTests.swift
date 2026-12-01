import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Client Zoom Controls and Screen Pinch", .serialized, .timeLimit(.minutes(1)))
struct ClientZoomControlsTests {
    @Test("Zooming in to 2x, 4x, and 8x keeps video clipped and utility strip hittable for zoom out")
    func zoomingInDoesNotBlockUtilityStripHitTesting() async throws {
        let store = makeConnectedStore()

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852)) { window in
            var measured = WorkspaceMeasuredFrames()
            let root = WorkspaceRootView(
                store: store,
                foldObservationOverride: .unavailable,
                onMeasuredFramesChange: { measured = $0 }
            )
            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.utilityStripFrame.width > 50 && measured.videoFrame.height > 100
            }

            let utilityHitPoints = [
                CGPoint(x: measured.utilityStripFrame.midX, y: measured.utilityStripFrame.midY),
                CGPoint(x: measured.utilityStripFrame.maxX - 160, y: measured.utilityStripFrame.midY),
                CGPoint(x: measured.utilityStripFrame.maxX - 24, y: measured.utilityStripFrame.midY)
            ]
            let displayLayer = try #require(store.videoRenderer.displayLayer)
            let displayContainer = try #require(findViewHosting(layer: displayLayer, in: window))
            let captureView = try #require(firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window))

            #expect(displayContainer.clipsToBounds)
            #expect(displayContainer.isUserInteractionEnabled == false)
            #expect(captureView.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) == true)
            #expect(captureView.pinchGestureRecognizer.cancelsTouchesInView == false)

            for scale in [CGFloat(2.0), 4.0, 8.0, 1.0] {
                store.setZoomScale(scale)
                try await waitUntilMainActor {
                    window.layoutIfNeeded()
                    return abs(displayLayer.bounds.width - measured.videoFrame.width * scale) <= 2
                }

                let containerFrameInWindow = displayContainer.convert(displayContainer.bounds, to: window)
                #expect(containerFrameInWindow.intersects(measured.utilityStripFrame) == false)
                #expect(abs(containerFrameInWindow.width - measured.videoFrame.width) <= 2)
                #expect(abs(containerFrameInWindow.height - measured.videoFrame.height) <= 2)
                for hitPoint in utilityHitPoints {
                    #expect(window.hitTest(hitPoint, with: nil) !== displayContainer)
                }
            }
            #expect(store.cursorState.zoomScale == 1.0)
            #expect(store.cursorState.viewportOffset == .zero)
        }
    }

    @Test("Scale button tap cycles 1 -> 2 -> 4 -> 8 -> 1 and advances from granular values")
    func scaleButtonTapCyclesThroughExpectedStops() {
        var scale: CGFloat = 1.0
        var visited: [CGFloat] = [scale]
        for _ in 0 ..< 4 {
            scale = ClientZoomPolicy.nextTapZoomScale(from: scale)
            visited.append(scale)
        }
        #expect(visited == [1.0, 2.0, 4.0, 8.0, 1.0])

        #expect(ClientZoomPolicy.nextTapZoomScale(from: 1.3) == 2.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 1.97) == 4.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 3.1) == 4.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 5.4) == 8.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 7.96) == 1.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: .nan) == 2.0)

        #expect(ClientZoomPolicy.formatZoomLabel(1.0) == "1x")
        #expect(ClientZoomPolicy.formatZoomLabel(1.3) == "1.3x")
        #expect(ClientZoomPolicy.formatZoomLabel(1.99) == "2x")
        #expect(ClientZoomPolicy.formatZoomLabel(4.0) == "4x")
        #expect(ClientZoomPolicy.formatZoomLabel(8.0) == "8x")
    }

    @Test("Scale button press-and-drag scrubs granular zoom levels including 1.3x and zooms back out")
    func scaleButtonDragScrubsGranularLevelsAndPreservesTapBehavior() {
        let center = CGPoint(x: 0.5, y: 0.5)
        var tapPhase: ZoomScaleGesturePhase = .idle
        #expect(tapPhase
            .update(currentScale: 1.0, viewportCenter: center, translation: CGSize(width: 3, height: 2)) == nil)
        #expect(tapPhase.isScrubbing == false)
        #expect(tapPhase.finish(currentScale: 1.0) == 2.0)
        #expect(tapPhase == .idle)

        var scrubPhase: ZoomScaleGesturePhase = .idle
        let atActivation = scrubPhase.update(
            currentScale: 1.0,
            viewportCenter: center,
            translation: CGSize(width: 8, height: 0)
        )
        #expect(atActivation == nil)
        #expect(scrubPhase.isScrubbing)

        let granular = scrubPhase.update(
            currentScale: 1.0,
            viewportCenter: center,
            translation: CGSize(width: 24, height: 0)
        )
        #expect(granular?.scale == 1.3)
        #expect(ClientZoomPolicy.formatZoomLabel(granular?.scale ?? 1.0) == "1.3x")

        let doubled = scrubPhase.update(
            currentScale: 1.3,
            viewportCenter: center,
            translation: CGSize(width: 50, height: 0)
        )
        #expect(doubled?.scale == 2.0)

        let maxZoom = scrubPhase.update(
            currentScale: 2.0,
            viewportCenter: center,
            translation: CGSize(width: 180, height: 0)
        )
        #expect(maxZoom?.scale == 8.0)

        let zoomedBackOut = scrubPhase.update(
            currentScale: 8.0,
            viewportCenter: center,
            translation: CGSize(width: -40, height: 0)
        )
        #expect(zoomedBackOut?.scale == 1.0)

        #expect(scrubPhase.finish(currentScale: 1.0) == nil)
        #expect(scrubPhase == .idle)

        var pullDownScrub: ZoomScaleGesturePhase = .idle
        let pulledDown = pullDownScrub.update(
            currentScale: 2.0,
            viewportCenter: center,
            translation: CGSize(width: 0, height: 10)
        )
        #expect(pulledDown == nil)
        #expect(pullDownScrub.isScrubbing)
        let slidLeft = pullDownScrub.update(
            currentScale: 2.0,
            viewportCenter: center,
            translation: CGSize(width: -42, height: 10)
        )
        #expect(slidLeft?.scale == 1.0)
        pullDownScrub.cancel()
        #expect(pullDownScrub == .idle)
    }

    @Test("Screen pinch zooms in around anchor, avoids single-finger release jump, and pinches out to 1x")
    func screenPinchZoomsInAnchoredAndPinchesOutCleanly() throws {
        let store = makeConnectedStore()
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        #expect(store.videoRenderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let anchorScreenPoint = CGPoint(x: 80, y: 45)

        let initialHostPoint = store.cursorState.normalizedPoint(
            for: anchorScreenPoint,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        #expect(abs(initialHostPoint.x - 0.25) < 0.001)
        #expect(abs(initialHostPoint.y - 0.25) < 0.001)

        captureView.handlePinch(state: .began, scale: 1.0, location: anchorScreenPoint, touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 2.5, location: anchorScreenPoint, touchCount: 2)
        #expect(abs(store.cursorState.zoomScale - 2.5) < 0.001)

        let anchoredAfterZoom = store.cursorState.normalizedPoint(
            for: anchorScreenPoint,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        #expect(abs(anchoredAfterZoom.x - initialHostPoint.x) < 0.001)
        #expect(abs(anchoredAfterZoom.y - initialHostPoint.y) < 0.001)

        let offsetBeforeSingleFingerLift = store.cursorState.viewportOffset
        captureView.handlePinch(state: .changed, scale: 2.5, location: CGPoint(x: 310, y: 175), touchCount: 1)
        #expect(store.cursorState.viewportOffset == offsetBeforeSingleFingerLift)

        captureView.handlePinch(state: .ended, scale: 2.5, location: .zero, touchCount: 0)
        #expect(store.cursorState.viewportOffset == offsetBeforeSingleFingerLift)
        #expect(captureView.pinchPhase == .idle)

        captureView.handlePinch(state: .began, scale: 1.0, location: anchorScreenPoint, touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 0.408, location: anchorScreenPoint, touchCount: 2)
        #expect(abs(store.cursorState.zoomScale - 1.02) < 0.001)
        captureView.handlePinch(state: .ended, scale: 0.408, location: anchorScreenPoint, touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.0)
        #expect(store.cursorState.viewportOffset == .zero)
    }

    @Test("Scrubbing after an off-center pinch skips unchanged activation and scales around viewport center")
    func scrubbingAfterOffCenterPinchPreservesViewportCenter() {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.85, y: 0.85))
        cursor.setZoomScale(
            2.54,
            anchoringHostPoint: CGPoint(x: 0.2, y: 0.2),
            at: CGPoint(x: 160, y: 90),
            in: CGSize(width: 320, height: 180),
            videoSize: CGSize(width: 320, height: 180)
        )
        #expect(abs(cursor.viewportOffset.x - 0.0031496) < 0.001)
        #expect(abs(cursor.viewportOffset.y - 0.0031496) < 0.001)

        var scrubPhase: ZoomScaleGesturePhase = .idle
        let atActivation = scrubPhase.update(
            currentScale: cursor.zoomScale,
            viewportCenter: cursor.activeViewportCenter,
            translation: CGSize(width: 8, height: 0)
        )
        #expect(scrubPhase.isScrubbing)
        #expect(atActivation == nil)

        let nextUpdate = scrubPhase.update(
            currentScale: cursor.zoomScale,
            viewportCenter: cursor.activeViewportCenter,
            translation: CGSize(width: 50, height: 0)
        )
        #expect(nextUpdate?.scale == 5.1)
        if let nextUpdate {
            cursor.setZoomScale(nextUpdate.scale, centeredAt: nextUpdate.anchorCenter)
        }
        let visibleSpan = 1.0 / cursor.zoomScale
        let centerX = cursor.viewportOffset.x + visibleSpan * 0.5
        let centerY = cursor.viewportOffset.y + visibleSpan * 0.5
        #expect(abs(centerX - 0.2) < 0.001)
        #expect(abs(centerY - 0.2) < 0.001)
    }

    @Test("Reversing an off-center scale drag through 1x restores the original zoomed crop")
    func reversingOffCenterScaleDragThroughOneXPreservesOriginalCrop() {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.85, y: 0.85))
        cursor.setZoomScale(
            2.5,
            anchoringHostPoint: CGPoint(x: 0.2, y: 0.2),
            at: CGPoint(x: 160, y: 90),
            in: CGSize(width: 320, height: 180),
            videoSize: CGSize(width: 320, height: 180)
        )
        let originalOffset = cursor.viewportOffset
        #expect(abs(originalOffset.x - 0.0) < 0.001)
        #expect(abs(originalOffset.y - 0.0) < 0.001)

        var scrubPhase: ZoomScaleGesturePhase = .idle
        _ = scrubPhase.update(
            currentScale: cursor.zoomScale,
            viewportCenter: cursor.activeViewportCenter,
            translation: CGSize(width: -8, height: 0)
        )
        if let down = scrubPhase.update(
            currentScale: cursor.zoomScale,
            viewportCenter: cursor.activeViewportCenter,
            translation: CGSize(width: -120, height: 0)
        ) {
            cursor.setZoomScale(down.scale, centeredAt: down.anchorCenter)
        }
        #expect(cursor.zoomScale == 1.0)
        #expect(cursor.viewportOffset == .zero)

        if let backUp = scrubPhase.update(
            currentScale: cursor.zoomScale,
            viewportCenter: cursor.activeViewportCenter,
            translation: CGSize(width: -7, height: 0)
        ) {
            cursor.setZoomScale(backUp.scale, centeredAt: backUp.anchorCenter)
        }
        #expect(abs(cursor.zoomScale - 2.5) < 0.001)
        #expect(abs(cursor.viewportOffset.x - originalOffset.x) < 0.001)
        #expect(abs(cursor.viewportOffset.y - originalOffset.y) < 0.001)
    }

    @Test("Off-center pinch hides predicted cursor overlay when pointer lies outside visible viewport")
    func offCenterPinchHidesCursorOverlayWhenCroppedOut() async throws {
        let store = makeConnectedStore()
        store.cursorState.applyAbsolutePosition(normalizedX: 0.9, normalizedY: 0.9)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)) { window in
            let host = UIHostingController(
                rootView: VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
            )
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return firstSubview(ofType: PredictedCursorIndicatorUIView.self, in: window) != nil
            }

            store.setZoomScale(
                2.5,
                anchoringHostPoint: CGPoint(x: 0.1, y: 0.1),
                at: CGPoint(x: 80, y: 45),
                in: CGSize(width: 320, height: 180)
            )
            host.rootView = VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
            try await waitUntilMainActor(timeout: .milliseconds(400)) {
                window.layoutIfNeeded()
                return firstSubview(ofType: PredictedCursorIndicatorUIView.self, in: window) == nil
            }

            store.setZoomScale(1.0)
            host.rootView = VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return firstSubview(ofType: PredictedCursorIndicatorUIView.self, in: window) != nil
            }
        }
    }

    @Test("Screen pinch is ignored while Face ID privacy lock is active")
    func screenPinchBlockedWhileFaceIDLocked() async {
        let lockController = FaceIDLockController(
            authPort: AlwaysAvailableBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(faceIDLockController: lockController)
        #expect(store.faceIDLockController.setLockEnabled(true))
        await store.handleScenePhaseChange(.inactive)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        captureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 3.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .ended, scale: 3.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.0)
    }
}

private struct AlwaysAvailableBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private extension ClientZoomControlsTests {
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
            hostName: "Studio Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        return store
    }

    func findViewHosting(layer target: CALayer, in root: UIView) -> UIView? {
        if root.layer.sublayers?.contains(where: { $0 === target }) == true {
            return root
        }
        for subview in root.subviews {
            if let match = findViewHosting(layer: target, in: subview) {
                return match
            }
        }
        return nil
    }

    func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
        if let match = root as? T {
            return match
        }
        for subview in root.subviews {
            if let match = firstSubview(ofType: type, in: subview) {
                return match
            }
        }
        return nil
    }

    func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for ClientZoomControlsTests condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
