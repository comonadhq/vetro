import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The picture moves so that the keys do not cover the pointer")
struct PictureLiftTests {
    static let screen = CGSize(width: 874, height: 402)
    private static let mac = CGSize(width: 2560, height: 1600)
    static let band: ClosedRange<CGFloat> = 48 ... 149
    static let shortMotionSeconds: TimeInterval = 0.05
    private static let interruptedMotionSeconds: TimeInterval = 5

    private func pointerY(_ cursor: PredictedCursorState) -> CGFloat {
        cursor.cursorPoint(in: Self.screen, videoSize: Self.mac).y.rounded()
    }

    private func show(_ cursor: inout PredictedCursorState, x: CGFloat = 0.5, y: CGFloat) {
        cursor.applyAbsolutePosition(normalizedX: x, normalizedY: y, isFromMouse: false)
        cursor.keepPointer(in: Self.band, videoSize: Self.mac, containerSize: Self.screen)
    }

    @Test("A low pointer comes above the keys, and the menu bar comes back [control:picture-lift-follows-pointer]")
    func liftFollowsThePointer() {
        var cursor = PredictedCursorState()
        show(&cursor, y: 0.9)
        #expect(pointerY(cursor) == 149)
        show(&cursor, y: 0.8)
        #expect(pointerY(cursor) == 109)
        show(&cursor, y: 0)
        #expect(cursor.pictureLift == 0)
        #expect(pointerY(cursor) == 0)
        show(&cursor, y: 0.9)
        cursor.keepPointer(in: nil, videoSize: Self.mac, containerSize: Self.screen)
        #expect(cursor.pictureLift == 0)
    }

    @Test(
        "A tap on the moved picture hits the drawn Mac point at each zoom [control:picture-lift-tap]",
        arguments: [CGFloat(1), 1.5, 4]
    )
    func tapHitsTheDrawnPoint(zoom: CGFloat) {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.7, y: 0.95), zoomScale: zoom)
        cursor.keepPointer(in: Self.band, videoSize: Self.mac, containerSize: Self.screen)
        let drawn = cursor.cursorPoint(in: Self.screen, videoSize: Self.mac)
        let hit = cursor.normalizedPoint(for: drawn, in: Self.screen, videoSize: Self.mac)
        #expect(abs(hit.x - 0.7) * Self.mac.width < 1)
        #expect(abs(hit.y - 0.95) * Self.mac.height < 1)
        #expect(drawn.y <= 149.5)
    }

    @Test(
        "A hardware mouse stays on its point, because the picture does not move under it [control:picture-lift-mouse]"
    )
    func mouseDoesNotMoveThePicture() {
        var cursor = PredictedCursorState()
        show(&cursor, y: 0.9)
        #expect(cursor.pictureLift > 0)
        cursor.applyAbsolutePosition(normalizedX: 0.5, normalizedY: 0.8)
        cursor.keepPointer(in: Self.band, videoSize: Self.mac, containerSize: Self.screen)
        #expect(cursor.pictureLift == 0)
    }

    @Test("A rotation gives the smallest move that the new keys need [control:picture-lift-rotation]")
    func rotationDoesNotKeepTheOldMove() {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 1))
        let landscape = CGSize(width: 1194, height: 834)
        cursor.keepPointer(in: 48 ... 497, videoSize: Self.mac, containerSize: landscape)
        #expect(cursor.pictureLift == 293.125)
        let portrait = CGSize(width: 834, height: 1194)
        let lift = cursor.lift(
            keepingPointerIn: 48 ... 857,
            videoSize: Self.mac,
            containerSize: portrait,
            startsFresh: true
        )
        #expect(lift == 0.625)
    }

    @Test("A pointer outside the enlarged part does not move the picture")
    func hiddenPointerDoesNotMoveThePicture() {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        cursor.setZoomScale(4, centeredAt: CGPoint(x: 0.5, y: 0.1))
        cursor.keepPointer(in: Self.band, videoSize: Self.mac, containerSize: Self.screen)
        #expect(cursor.pictureLift == 0)
    }

    @MainActor
    struct Region {
        let store: WorkspaceStore
        let window: UIWindow

        var shownY: CGFloat {
            store.cursorState.cursorPoint(
                in: PictureLiftTests.screen,
                videoSize: store.videoRenderer.videoSize
            ).y.rounded()
        }

        func settles(at y: CGFloat) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(3)
            while shownY != y || store.screenState.pictureTarget != nil, ContinuousClock.now < deadline {
                window.layoutIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
            return shownY == y
        }

        func staysAway(from y: CGFloat) async -> Bool {
            for _ in 0 ..< 3 {
                window.layoutIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
            return shownY != y
        }
    }

    @MainActor
    private func withRegion(
        model: ScreenModel,
        cursor: PredictedCursorState,
        _ body: @MainActor (Region) async throws -> Void
    ) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        store.applyScreenSetup(ScreenSetup(model: model, view: .full, isKeyboardShown: true))
        store.cursorState = cursor
        store.screenState.pictureMotionSeconds = Self.shortMotionSeconds
        try await mount(store, band: Self.band, body)
    }

    @MainActor
    func mount(
        _ store: WorkspaceStore,
        band: ClosedRange<CGFloat>?,
        _ body: @MainActor (Region) async throws -> Void
    ) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: Self.screen)) { window in
            let host = UIHostingController(rootView: WorkspaceVideoRegionView(
                store: store,
                hostName: "Studio Mac",
                isPrivacyLocked: false,
                showsPointer: true,
                uncoveredBand: band,
                buttons: .null
            ).frame(width: Self.screen.width, height: Self.screen.height))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await body(Region(store: store, window: window))
        }
    }

    @MainActor
    @Test("A zoom from the Mac panel keeps the pointer above the keys [control:picture-lift-zoom]")
    func panelZoomKeepsThePointerAboveTheKeys() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.1, y: 0.8), zoomScale: 2)
        try await withRegion(model: .pointer, cursor: start) { region in
            #expect(await region.settles(at: 149))
            region.store.setZoomScale(1, centeredAt: nil)
            #expect(region.shownY == 229)
            #expect(await region.settles(at: 149))
        }
    }

    @MainActor
    @Test("A new Mac display keeps the pointer above the keys [control:picture-lift-new-display]")
    func newDisplayKeepsThePointerAboveTheKeys() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .pointer, cursor: start) { region in
            let renderer = region.store.videoRenderer
            FixturePicture.present(on: renderer, size: CGSize(width: 3440, height: 1000))
            #expect(await region.settles(at: 149))
            FixturePicture.present(on: renderer, size: CGSize(width: 2560, height: 1600))
            #expect(region.shownY > 149)
            #expect(await region.settles(at: 149))
            FixturePicture.present(on: renderer, size: CGSize(width: 3440, height: 1000))
            #expect(region.shownY == 90)
            #expect(await region.settles(at: 149))
        }
    }

    @MainActor
    @Test("The picture stops under a finger that lands while it moves back [control:picture-lift-stops-for-finger]")
    func fingerStopsTheMovingPicture() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .touch, cursor: start) { region in
            let store = region.store
            region.window.layoutIfNeeded()
            store.screenState.typingView = .typing
            #expect(await region.settles(at: 149))
            let raised = store.cursorState.pictureLift
            store.screenState.pictureMotionSeconds = Self.interruptedMotionSeconds
            store.screenState.typingView = .idle
            while store.cursorState.pictureLift == raised {
                region.window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(4))
            }
            store.pausePictureMotion()
            store.screenState.pictureMotionSeconds = Self.shortMotionSeconds
            store.pictureTouchEngine.activeTouches = [1: CGPoint(x: 400, y: 100)]
            let held = store.cursorState.pictureLift
            #expect(held > 0)
            _ = await region.staysAway(from: 0)
            #expect(store.cursorState.pictureLift == held)
            store.pictureTouchEngine.activeTouches = [:]
            #expect(await region.settles(at: 362))
        }
    }

    @MainActor
    @Test("The picture stays still while a Pencil comes near [control:picture-lift-pencil]")
    func pencilHoverDoesNotMoveThePicture() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .touch, cursor: start) { region in
            let store = region.store
            region.window.layoutIfNeeded()
            store.screenState.typingView = .typing
            #expect(await region.settles(at: 149))
            let raised = store.cursorState.pictureLift
            let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(origin: .zero, size: Self.screen)
            for y in [120, 180] as [CGFloat] {
                picture.hoverChanged(.changed, at: CGPoint(x: 437, y: y), isPencil: true)
                _ = await region.staysAway(from: 0)
                #expect(region.shownY == y)
                #expect(store.cursorState.pictureLift == raised)
            }
            picture.hoverChanged(.ended, at: CGPoint(x: 437, y: 180), isPencil: true)
            _ = await region.staysAway(from: 0)
            #expect(store.cursorState.pictureLift == raised)
            #expect(!store.cursorState.isMousePointer)
        }
    }

    @MainActor
    @Test("The picture moves for the first letter when a resting finger lifts [control:picture-lift-resting-finger]")
    func liftWaitsForTheRestingFinger() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .touch, cursor: start) { region in
            region.store.pictureTouchEngine.activeTouches = [1: CGPoint(x: 400, y: 100)]
            region.store.screenState.typingView = .typing
            #expect(await region.staysAway(from: 149))
            region.store.pictureTouchEngine.activeTouches = [:]
            #expect(await region.settles(at: 149))
        }
    }

    @MainActor
    @Test("A pinch that iOS cancels also moves the picture above the keys [control:picture-lift-pinch-cancel]")
    func cancelledPinchSettlesTheZoom() async throws {
        let (store, _) = try await FullScreenTrackpadModeTests().makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(origin: .zero, size: Self.screen)
        let point = CGPoint(x: 437, y: 40)
        view.handlePinch(state: .began, scale: 1, location: point, touchCount: 2)
        view.handlePinch(state: .changed, scale: 1.3, location: point, touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.3)
        #expect(store.cursorState.settledZoomCount == 0)
        view.handlePinch(state: .cancelled, scale: 1.3, location: point, touchCount: 0)
        #expect(store.cursorState.settledZoomCount == 1)
    }

    @Test("Only floating keys give an uncovered band")
    func bandNeedsFloatingKeys() {
        let landscape = FoldGeometrySnapshot(
            containerSize: Self.screen,
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            view: .full
        )
        #expect(FoldGeometryAdapter.computeLayout(for: landscape).uncoveredBand == Self.band)
        var closed = landscape
        closed.isKeyboardShown = false
        #expect(FoldGeometryAdapter.computeLayout(for: closed).uncoveredBand == nil)
        let portrait = FoldGeometrySnapshot(containerSize: CGSize(width: 402, height: 874), view: .full)
        #expect(FoldGeometryAdapter.computeLayout(for: portrait).uncoveredBand == nil)
    }
}

@MainActor
extension PictureLiftTests {
    @Test("A mouse click on a raised picture goes down and up at one place [control:picture-lift-mouse-click]")
    func mouseClickHoldsThePicture() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .touch, cursor: start) { region in
            let store = region.store
            region.window.layoutIfNeeded()
            store.screenState.typingView = .typing
            #expect(await region.settles(at: 149))
            let raised = store.cursorState.pictureLift
            _ = store.physicalPointerTracker.handleIndirectPointerBegan(
                location: CGPoint(x: 0.5, y: 0.7),
                in: CGSize(width: 1, height: 1),
                buttons: [.left],
                cursor: &store.cursorState
            )
            _ = await region.staysAway(from: 0)
            #expect(store.cursorState.isMousePointer)
            #expect(store.cursorState.pictureLift == raised)
            _ = store.physicalPointerTracker.releaseAllHeldButtons(cursor: store.cursorState)
            _ = await region.staysAway(from: 0)
            #expect(store.cursorState.pictureLift == raised)
            store.cursorState.applyAbsolutePosition(normalizedX: 0.5, normalizedY: 0.71)
            #expect(await region.settles(at: 285))
        }
    }

    @Test(
        "A pointer that moves during the motion gets the place of the new layout [control:picture-lift-moving-pointer]"
    )
    func pointerMovesDuringTheMotion() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .pointer, cursor: start) { region in
            #expect(await region.settles(at: 149))
            let store = region.store
            FixturePicture.present(on: store.videoRenderer, size: CGSize(width: 3440, height: 1000))
            let began = ContinuousClock.now
            for step in 0 ..< 10 {
                region.window.layoutIfNeeded()
                let y = 0.9 + CGFloat(step % 2) * 0.004
                store.cursorState.applyAbsolutePosition(normalizedX: 0.5, normalizedY: y, isFromMouse: false)
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(ContinuousClock.now - began < .seconds(2))
            #expect(store.screenState.pictureTarget == nil)
            #expect(abs(store.cursorState.pictureLift - 154.6) < 0.2)
        }
    }

    @Test(
        "The picture stops under a Pencil that comes near while it moves back [control:picture-lift-stops-for-pencil]"
    )
    func pencilStopsTheMovingPicture() async throws {
        let start = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.9))
        try await withRegion(model: .touch, cursor: start) { region in
            let store = region.store
            region.window.layoutIfNeeded()
            store.screenState.typingView = .typing
            #expect(await region.settles(at: 149))
            let raised = store.cursorState.pictureLift
            store.screenState.pictureMotionSeconds = Self.interruptedMotionSeconds
            store.screenState.typingView = .idle
            while store.cursorState.pictureLift == raised {
                region.window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(4))
            }
            let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(origin: .zero, size: Self.screen)
            picture.hoverChanged(.began, at: CGPoint(x: 437, y: 120), isPencil: true)
            store.screenState.pictureMotionSeconds = Self.shortMotionSeconds
            let held = store.cursorState.pictureLift
            #expect(held > 0)
            _ = await region.staysAway(from: 0)
            #expect(store.cursorState.pictureLift == held)
            #expect(region.shownY == 120)
            picture.hoverChanged(.ended, at: CGPoint(x: 437, y: 120), isPencil: true)
            #expect(await region.settles(at: (120 + held).rounded()))
            #expect(store.cursorState.pictureLift == 0)
        }
    }
}
