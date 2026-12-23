import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FoldablePoseLayoutTests {
    func assertMountedWorkspaceHasNoOverlap(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        expectedVideoAboveCrease: CGRect? = nil,
        expectedVideoLeadingCrease: CGRect? = nil,
        expectedDisjointCrease: CGRect? = nil
    ) async throws {
        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(
                rootView: WorkspaceRootView(
                    store: store,
                    foldObservationOverride: observation,
                    onMeasuredFramesChange: { measured = $0 }
                )
            )
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                guard let videoView = Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window),
                      let trackpadView = Self.firstSubview(ofType: TrackpadControlUIView.self, in: window)
                else {
                    return false
                }
                return videoView.bounds.width > 10
                    && trackpadView.bounds.width > 10
                    && measured.toolButtonFrame.width > 10
            }

            let safeInsets = host.view.safeAreaInsets
            let safeOrigin = CGPoint(x: safeInsets.left, y: safeInsets.top)
            let videoView = try #require(Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window))
            let trackpadView = try #require(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window))
            let videoRect = videoView.convert(videoView.bounds, to: window)
                .offsetBy(dx: -safeOrigin.x, dy: -safeOrigin.y)
            let trackpadRect = trackpadView.convert(trackpadView.bounds, to: window)
                .offsetBy(dx: -safeOrigin.x, dy: -safeOrigin.y)
            let screenBounds = windowFrame.offsetBy(dx: -safeOrigin.x, dy: -safeOrigin.y)
            let creaseExpectation: CreaseExpectation? = if let horizontalCrease = expectedVideoAboveCrease {
                .above(horizontalCrease)
            } else if let verticalCrease = expectedVideoLeadingCrease {
                .leading(verticalCrease)
            } else if let disjointCrease = expectedDisjointCrease {
                .disjoint(disjointCrease)
            } else {
                nil
            }
            assertRegionFramesSeparate(
                videoRect: videoRect,
                trackpadRect: trackpadRect,
                screenBounds: screenBounds,
                creaseExpectation: creaseExpectation
            )
        }
    }

    enum CreaseExpectation {
        case above(CGRect)
        case leading(CGRect)
        case disjoint(CGRect)
    }

    func assertRegionFramesSeparate(
        videoRect: CGRect,
        trackpadRect: CGRect,
        screenBounds: CGRect,
        creaseExpectation: CreaseExpectation?
    ) {
        #expect(videoRect.width > 100)
        #expect(videoRect.height > 80)
        #expect(trackpadRect.width > 100)
        #expect(trackpadRect.height > 80)
        #expect(videoRect.intersects(trackpadRect) == false)
        #expect(screenBounds.insetBy(dx: -1, dy: -1).contains(videoRect))
        #expect(screenBounds.insetBy(dx: -1, dy: -1).contains(trackpadRect))

        switch creaseExpectation {
        case let .above(horizontalCrease):
            #expect(videoRect.maxY <= horizontalCrease.minY + 1)
            #expect(trackpadRect.minY >= horizontalCrease.maxY - 1)
        case let .leading(verticalCrease):
            #expect(videoRect.maxX <= verticalCrease.minX + 1)
            #expect(trackpadRect.minX >= verticalCrease.maxX - 1)
        case let .disjoint(disjointCrease):
            #expect(videoRect.intersects(disjointCrease) == false)
            #expect(trackpadRect.intersects(disjointCrease) == false)
        case .none:
            break
        }
    }

    func assertMountedKeyboardFitsPane(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        activeCrease: CGRect
    ) async throws {
        let requiredKeys = ["fn", "space", "return", "left", "down", "up", "right"]
        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            var keyFrames: [String: CGRect] = [:]
            let root = WorkspaceRootView(
                store: store,
                foldObservationOverride: observation,
                onMeasuredFramesChange: { measured = $0 }
            )
            .onPreferenceChange(MacKeyboardKeyFramesKey.self) { keyFrames = $0 }
            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.keyboardFrame.width > 10
                    && requiredKeys.allSatisfy { keyFrames[$0] != nil }
            }

            #expect(measured.videoFrame.intersects(activeCrease) == false)
            #expect(measured.keyboardFrame.intersects(activeCrease) == false)

            let frames = try requiredKeys.map { try #require(keyFrames[$0]) }
            for frame in frames {
                #expect(frame.width >= 17)
                #expect(frame.height >= 24)
                #expect(frame.minX >= -1)
                #expect(frame.maxX <= measured.keyboardFrame.width + 1)
                #expect(frame.minY >= -1)
                #expect(frame.maxY <= measured.keyboardFrame.height + 1)
            }
            for index in frames.indices {
                for other in frames.indices where other > index {
                    let lhs = frames[index].insetBy(dx: 0.5, dy: 0.5)
                    let rhs = frames[other].insetBy(dx: 0.5, dy: 0.5)
                    #expect(lhs.intersects(rhs) == false)
                }
            }
        }
    }

    static func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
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

    func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for foldable layout view frames")
                throw ProtocolError.invalidState(expected: "layout frames ready", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
