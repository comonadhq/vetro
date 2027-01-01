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
    @Test("Zooming in to 8x keeps the picture clipped and the tool button hittable")
    func zoomingInDoesNotBlockTheToolButton() async throws {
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
                return measured.toolButtonFrame.width > 40 && measured.videoFrame.height > 100
            }

            let toolHitPoints = [
                CGPoint(x: measured.toolButtonFrame.midX, y: measured.toolButtonFrame.midY)
            ]
            let displayLayer = try #require(store.videoRenderer.displayLayer)
            let displayContainer = try #require(findViewHosting(layer: displayLayer, in: window))
            let captureView = try #require(firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window))

            #expect(displayContainer.clipsToBounds)
            #expect(displayContainer.isUserInteractionEnabled == false)
            #expect(captureView.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) == true)
            #expect(captureView.pinchGestureRecognizer.cancelsTouchesInView == false)

            for scale in [CGFloat(8.0), 1.0] {
                store.setZoomScale(scale)
                try await waitUntilMainActor {
                    window.layoutIfNeeded()
                    return abs(displayLayer.bounds.width - measured.videoFrame.width * scale) <= 2
                        && abs(displayContainer.bounds.height - measured.videoFrame.height) <= 2
                }

                let containerFrameInWindow = displayContainer.convert(displayContainer.bounds, to: window)
                #expect(containerFrameInWindow.intersects(measured.toolButtonFrame) == false)
                #expect(abs(containerFrameInWindow.width - measured.videoFrame.width) <= 2)
                #expect(abs(containerFrameInWindow.height - measured.videoFrame.height) <= 2)
                for hitPoint in toolHitPoints {
                    #expect(window.hitTest(hitPoint, with: nil) !== displayContainer)
                }
            }
            #expect(store.cursorState.zoomScale == 1.0)
            #expect(store.cursorState.viewportOffset == .zero)
        }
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

    @Test("The picture region waits for the end of a pinch [control:zoom-moves-after-the-pinch]")
    func regionWaitsForTheEndOfThePinch() {
        let store = makeConnectedStore()
        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let point = CGPoint(x: 160, y: 90)
        for end in [UIGestureRecognizer.State.ended, .cancelled] {
            store.setZoomScale(1)
            #expect(store.cursorState.settledZoom == 1)
            captureView.handlePinch(state: .began, scale: 1, location: point, touchCount: 2)
            for scale in [1.4, 2.2, 3] as [CGFloat] {
                captureView.handlePinch(state: .changed, scale: scale, location: point, touchCount: 2)
                #expect(store.cursorState.zoomScale == scale)
                #expect(store.cursorState.settledZoom == 1, "\(scale)")
            }
            captureView.handlePinch(state: end, scale: 3, location: point, touchCount: 0)
            #expect(store.cursorState.settledZoom == 3)
        }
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

        #expect(ClientZoomPolicy.scrubbedZoomScale(startScale: 2.54, horizontalDelta: 0.1) == 2.54)
        #expect(ClientZoomPolicy.scrubbedZoomScale(startScale: 2.56, horizontalDelta: -0.1) == 2.56)
        #expect(
            scrubPhase.update(
                currentScale: cursor.zoomScale,
                viewportCenter: cursor.activeViewportCenter,
                translation: CGSize(width: 8.1, height: 0)
            ) == nil
        )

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
        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        captureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 3.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .ended, scale: 3.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.0)
    }
}

@MainActor
@Suite("Client Zoom Policy", .serialized, .timeLimit(.minutes(1)))
struct ClientZoomPolicyTests {
    @Test("A tap on the zoom pill goes to 2x and back, and from each other zoom to 1x [control:zoom-pill-tap]")
    func pillTapGoesToTwoAndBack() {
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 1.0) == 2.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: 1.04) == 2.0)
        #expect(ClientZoomPolicy.nextTapZoomScale(from: .nan) == 2.0)
        for scale in [1.1, 1.3, 2.0, 3.1, 8.0] as [CGFloat] {
            #expect(ClientZoomPolicy.nextTapZoomScale(from: scale) == 1.0, "\(scale)")
        }

        #expect(ClientZoomPolicy.formatZoomLabel(1.0) == "1x")
        #expect(ClientZoomPolicy.formatZoomLabel(1.3) == "1.3x")
        #expect(ClientZoomPolicy.formatZoomLabel(1.99) == "2x")
        #expect(ClientZoomPolicy.formatZoomLabel(4.0) == "4x")
        #expect(ClientZoomPolicy.formatZoomLabel(8.0) == "8x")
    }

    @Test("Scale button press-and-drag scrubs granular zoom levels including 1.3x and zooms back out")
    func scaleButtonDragScrubsGranularLevelsAndPreservesTapBehavior() {
        let center = CGPoint(x: 0.5, y: 0.5)
        func step(
            _ phase: inout ZoomScaleGesturePhase,
            _ scale: CGFloat,
            _ dx: CGFloat,
            _ dy: CGFloat = 0
        ) -> CGFloat? {
            phase.update(currentScale: scale, viewportCenter: center, translation: CGSize(width: dx, height: dy))?.scale
        }

        var tapPhase: ZoomScaleGesturePhase = .idle
        #expect(step(&tapPhase, 1.0, 3, 2) == nil)
        #expect(tapPhase.isScrubbing == false)
        #expect(tapPhase.finish(currentScale: 1.0) == 2.0)
        #expect(tapPhase == .idle)

        var scrubPhase: ZoomScaleGesturePhase = .idle
        #expect(step(&scrubPhase, 1.0, 8) == nil)
        #expect(scrubPhase.isScrubbing)

        let granular = step(&scrubPhase, 1.0, 24)
        #expect(granular == 1.3)
        #expect(ClientZoomPolicy.formatZoomLabel(granular ?? 1.0) == "1.3x")
        #expect(step(&scrubPhase, 1.3, 50) == 2.0)
        #expect(step(&scrubPhase, 2.0, 180) == 8.0)
        #expect(step(&scrubPhase, 8.0, -40) == 1.0)
        #expect(scrubPhase.finish(currentScale: 1.0) == nil)
        #expect(scrubPhase == .idle)

        var pullDownScrub: ZoomScaleGesturePhase = .idle
        #expect(step(&pullDownScrub, 2.0, 0, 10) == nil)
        #expect(pullDownScrub.isScrubbing)
        #expect(step(&pullDownScrub, 2.0, -42, 10) == 1.0)
        pullDownScrub.cancel()
        #expect(pullDownScrub == .idle)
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
