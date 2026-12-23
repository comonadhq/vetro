import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The picture moves so that the keys do not cover the pointer")
struct PictureLiftTests {
    private static let screen = CGSize(width: 874, height: 402)
    private static let mac = CGSize(width: 2560, height: 1600)
    private static let band: ClosedRange<CGFloat> = 48 ... 149

    private func pointerY(_ cursor: PredictedCursorState) -> CGFloat {
        cursor.cursorPoint(in: Self.screen, videoSize: Self.mac).y.rounded()
    }

    private func show(_ cursor: inout PredictedCursorState, x: CGFloat = 0.5, y: CGFloat) {
        cursor.applyAbsolutePosition(normalizedX: x, normalizedY: y)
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
        var cursor = PredictedCursorState(zoomScale: zoom)
        show(&cursor, x: 0.7, y: 0.95)
        let drawn = cursor.cursorPoint(in: Self.screen, videoSize: Self.mac)
        let hit = cursor.normalizedPoint(for: drawn, in: Self.screen, videoSize: Self.mac)
        #expect(abs(hit.x - 0.7) * Self.mac.width < 1)
        #expect(abs(hit.y - 0.95) * Self.mac.height < 1)
        #expect(drawn.y <= 149.5)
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
