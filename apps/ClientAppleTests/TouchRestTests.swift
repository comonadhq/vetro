import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("A touch in the place of a closed message", .serialized, .timeLimit(.minutes(1)))
struct TouchRestTests {
    @Test("A touch where a strip or a panel just closed sends nothing to the Mac [control:client-touch-rest]")
    func touchAfterTheCloseIsNoInput() async throws {
        for opensPanel in [false, true] {
            let store = ApprovalFixture.makeConnectedStore()
            let request = try ApprovalRequest.sample()
            store.applyApprovalControl(.approvalRequest(request))
            try await withWorkspace(store) { frames, window in
                try await waitForClientCondition(timeout: .seconds(20)) { frames().statusBannerFrame.height > 20 }
                if opensPanel {
                    store.openApproval(request.id)
                    try await waitForClientCondition(timeout: .seconds(20)) { frames().panelFrame.height > 100 }
                }
                let shown = opensPanel ? frames().panelFrame : frames().statusBannerFrame
                let place = CGPoint(x: shown.midX, y: opensPanel ? shown.maxY - 60 : shown.midY)
                #expect(!Self.reachesTheMac(place, in: window))

                store.applyApprovalControl(.approvalEnded(id: request.id, .done))
                store.closeApproval(request.id)
                try await waitForClientCondition(timeout: .seconds(20)) { frames().statusBannerFrame.isEmpty }
                #expect(!Self.reachesTheMac(place, in: window))
                try await waitForClientCondition(timeout: .seconds(20)) { Self.reachesTheMac(place, in: window) }
            }
        }
    }

    @Test("Only the place that a message leaves rests [control:client-touch-rest-place]")
    func onlyTheFreePlaceRests() {
        let two = CGRect(x: 10, y: 50, width: 380, height: 150)
        let one = CGRect(x: 10, y: 50, width: 380, height: 70)
        let low = CGRect(x: 10, y: 400, width: 380, height: 70)

        #expect(TouchRestView.uncovered(from: nil, to: one) == nil)
        #expect(TouchRestView.uncovered(from: one, to: nil) == one)
        #expect(TouchRestView.uncovered(from: one, to: two) == nil)
        #expect(TouchRestView.uncovered(from: one, to: low) == one)
        #expect(TouchRestView.uncovered(from: two, to: one) == CGRect(x: 10, y: 120, width: 380, height: 80))
        #expect(TouchRestView.uncovered(from: two, to: one.offsetBy(dx: 0, dy: 80))
            == CGRect(x: 10, y: 50, width: 380, height: 80))
        #expect(TouchRestView.uncovered(from: one, to: one.insetBy(dx: 0, dy: 8)) == nil)
    }

    private static func reachesTheMac(_ place: CGPoint, in window: UIWindow) -> Bool {
        sequence(first: window.hitTest(place, with: nil), next: { $0?.superview }).prefix { $0 != nil }.contains {
            $0 is IndirectPointerCaptureUIView || $0 is TrackpadControlUIView || $0 is KeyboardTouchUIView
        }
    }

    private func withWorkspace(
        _ store: WorkspaceStore,
        body: @MainActor (() -> WorkspaceMeasuredFrames, UIWindow) async throws -> Void
    ) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                foldObservationOverride: .unavailable,
                observesHardwareInput: false,
                onMeasuredFramesChange: { measured = $0 }
            ))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await body({ measured }, window)
        }
    }
}
