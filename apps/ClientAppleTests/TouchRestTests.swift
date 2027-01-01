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
        for opensPanel in FullRun.isOn ? [false, true] : [true] {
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

    @Test("The old and the new place of a new message rest [control:client-touch-rest-place]")
    func bothPlacesOfANewMessageRest() {
        let two = CGRect(x: 10, y: 50, width: 380, height: 150)
        let one = CGRect(x: 10, y: 50, width: 380, height: 70)
        let low = CGRect(x: 10, y: 400, width: 380, height: 70)

        for isNew in [false, true] {
            #expect(TouchRest.place(from: nil, to: nil, isNew: isNew) == nil)
            #expect(TouchRest.place(from: nil, to: one, isNew: isNew) == one)
            #expect(TouchRest.place(from: one, to: nil, isNew: isNew) == one)
        }
        #expect(TouchRest.place(from: two, to: one, isNew: true) == two)
        #expect(TouchRest.place(from: one, to: two, isNew: true) == two)
        #expect(TouchRest.place(from: one, to: low, isNew: true) == one.union(low))

        #expect(TouchRest.place(from: one, to: two, isNew: false) == nil)
        #expect(TouchRest.place(from: one, to: low, isNew: false) == one)
        #expect(TouchRest.place(from: two, to: one, isNew: false) == CGRect(x: 10, y: 120, width: 380, height: 80))
        #expect(TouchRest.place(from: two, to: one.offsetBy(dx: 0, dy: 80), isNew: false)
            == CGRect(x: 10, y: 50, width: 380, height: 80))
        #expect(TouchRest.place(from: one, to: one.insetBy(dx: 0, dy: 8), isNew: false) == nil)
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
            ).environment(\.touchRestTime, .milliseconds(700)))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await body({ measured }, window)
        }
    }
}
