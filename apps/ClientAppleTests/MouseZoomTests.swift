import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The Arrow Stays Under the Mouse", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MouseZoomTests {
    private static let size = CGSize(width: 320, height: 180)
    private static let nearTheEdge = CGPoint(x: 304, y: 90)

    @Test(
        "With the zoom, the hover, the press and the release have the place of the mouse [control:client-mouse-zoom]"
    )
    func zoomKeepsTheArrowUnderTheMouse() async throws {
        let (fixture, picture) = try await openPicture()
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        fixture.store.setZoomScale(2, centeredAt: CGPoint(x: 0.5, y: 0.5))

        picture.hoverChanged(.changed, at: Self.nearTheEdge, isPencil: false)
        let afterTheHover = arrow(of: fixture.store)
        let touch = SyntheticIndirectTouch(location: Self.nearTheEdge)
        picture.touchesBegan([touch], with: nil)
        picture.touchesEnded([touch], with: nil)
        await fixture.store.sendQueueTail?.value

        #expect(isNear(afterTheHover, Self.nearTheEdge))
        #expect(isNear(arrow(of: fixture.store), Self.nearTheEdge))
        #expect(fixture.store.cursorState.viewportOffset.x > 0.25)
        let places = await fixture.transport.sentSurfaceInputs.compactMap { input -> Float? in
            switch input.event {
            case let .pointerMove(x, _), let .pointerButton(_, _, x, _): x
            default: nil
            }
        }
        #expect(places.count == 4)
        #expect(places.allSatisfy { abs($0 - 0.775) < 0.001 })
    }

    @Test("A pinch on the trackpad of the iPad keeps the arrow under the pointer [control:client-mouse-pinch]")
    func pinchKeepsTheArrowUnderTheMouse() async throws {
        let (fixture, picture) = try await openPicture()
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        picture.hoverChanged(.changed, at: Self.nearTheEdge, isPencil: false)
        pinch(on: picture, to: 2, at: Self.nearTheEdge)
        let place = CGPoint(x: 160, y: 90)
        picture.hoverChanged(.changed, at: place, isPencil: false)
        #expect(isNear(arrow(of: fixture.store), place))

        pinch(on: picture, to: 0.5, at: place)

        #expect(fixture.store.cursorState.zoomScale == 1)
        #expect(isNear(arrow(of: fixture.store), place))
    }

    @Test("In View-Only, the arrow also follows a mouse with a button down [control:client-mouse-view-only]")
    func viewOnlyArrowFollowsThePress() async throws {
        let (fixture, picture) = try await openPicture(inputEnabled: false)
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        let touch = SyntheticIndirectTouch(location: CGPoint(x: 80, y: 90))
        picture.touchesBegan([touch], with: nil)
        #expect(isNear(arrow(of: fixture.store), CGPoint(x: 80, y: 90)))
        touch.location = CGPoint(x: 240, y: 90)
        picture.touchesMoved([touch], with: nil)
        #expect(isNear(arrow(of: fixture.store), CGPoint(x: 240, y: 90)))
        await fixture.store.sendQueueTail?.value
        #expect(await fixture.transport.sentSurfaceInputs.isEmpty)
    }

    @Test("While a guide card is over the picture, the pointer of iPadOS stays [control:client-pointer-guide]")
    func guideCardKeepsThePointer() async throws {
        let (fixture, _) = try await openPicture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.touchAndToolbar.practice = nil
        store.touchAndToolbar.waitingHint = nil
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: Self.size)) { window in
            let host = UIHostingController(rootView: WorkspaceVideoRegionView(
                store: store,
                hostName: "Studio Mac",
                isPrivacyLocked: false,
                showsPointer: true,
                uncoveredBand: nil,
                buttons: .null
            ))
            window.rootViewController = host
            window.makeKeyAndVisible()
            for (hint, showsOwnArrow) in [(HintTopic?.none, true), (.tool(.pointer), false), (nil, true)] {
                store.applyScreenSetup(.pointerFull)
                store.touchAndToolbar.waitingHint = hint
                try await waitForClientCondition(label: "the pointer with \(String(describing: hint))") {
                    window.layoutIfNeeded()
                    return picture(in: window)?.showsOwnArrow == showsOwnArrow
                }
            }
        }
    }

    private func openPicture(
        inputEnabled: Bool = true
    ) async throws -> (DisplayFocusClientFixture, IndirectPointerCaptureUIView) {
        let fixture = try await makeDisplayFocusClientFixture(inputEnabled: inputEnabled)
        try await waitForClientCondition(label: "the first picture") {
            fixture.store.videoRenderer.videoSize.width > 0
        }
        let picture = IndirectPointerCaptureUIView(store: fixture.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(origin: .zero, size: Self.size)
        return (fixture, picture)
    }

    private func pinch(on picture: IndirectPointerCaptureUIView, to scale: CGFloat, at place: CGPoint) {
        picture.handlePinch(state: .began, scale: 1, location: place, touchCount: 0)
        picture.handlePinch(state: .changed, scale: scale, location: place, touchCount: 0)
        picture.handlePinch(state: .ended, scale: scale, location: place, touchCount: 0)
    }

    private func arrow(of store: WorkspaceStore) -> CGPoint {
        store.cursorState.cursorPoint(in: Self.size, videoSize: store.videoRenderer.videoSize)
    }

    private func isNear(_ point: CGPoint, _ other: CGPoint) -> Bool {
        hypot(point.x - other.x, point.y - other.y) < 0.5
    }

    private func picture(in view: UIView) -> IndirectPointerCaptureUIView? {
        view as? IndirectPointerCaptureUIView ?? view.subviews.lazy.compactMap(picture).first
    }
}
