import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import Testing

@Suite("Place of the Text Cursor")
struct CursorPlaceTests {
    private static let session = UUID()

    @Test("The place on the shown display is the place that the phone draws [control:text-cursor-place]")
    func displayPlace() throws {
        let geometry = try InputSurfaceGeometry.display(
            surface: SurfaceToken(sessionID: Self.session, revision: 4),
            id: 2,
            bounds: DisplayBounds(originX: 1920, originY: -200, width: 1000, height: 500)
        )
        let place = try #require(geometry.cursorPlace(of: CGRect(x: 2170, y: 50, width: 0, height: 25)))
        #expect(try place == TextCursorPlace(surfaceRevision: 4, left: 0.25, top: 0.5, right: 0.25, bottom: 0.55))
        #expect(geometry.cursorPlace(of: CGRect(x: 1900, y: 50, width: 0, height: 25)) == nil)

        let half = try #require(geometry.cursorPlace(of: CGRect(x: 1820, y: 50, width: 400, height: 25)))
        #expect(half.left == 0)
        #expect(half.right == 0.3)
    }

    @Test(
        "A field counts as shown when a part of it is on the shown display [control:text-field-shown]",
        arguments: [
            (CGRect(x: 1000, y: 0, width: 921, height: 50), true),
            (CGRect(x: 1000, y: 0, width: 920, height: 50), false),
            (CGRect(x: 2919, y: 299, width: 400, height: 4000), true),
            (CGRect(x: 2920, y: 0, width: 400, height: 50), false),
            (CGRect(x: 2000, y: 300, width: 400, height: 50), false),
            (CGRect(x: 2000, y: -300, width: 400, height: 100), false),
            (CGRect(x: 0, y: -4000, width: 9000, height: 9000), true)
        ]
    )
    func partOfAFieldIsShown(field: CGRect, isShown: Bool) throws {
        let geometry = try InputSurfaceGeometry.display(
            surface: SurfaceToken(sessionID: Self.session, revision: 4),
            id: 2,
            bounds: DisplayBounds(originX: 1920, originY: -200, width: 1000, height: 500)
        )
        #expect(geometry.shows(field) == isShown)
    }

    @Test("The place in a focused window is the inverse of the pointer place [control:text-cursor-place-window]")
    func windowPlace() throws {
        let window = try WindowInputGeometry(
            identity: WindowIdentity(windowID: 9, ownerPID: 10, catalogRevision: 3),
            surface: SurfaceToken(sessionID: Self.session, revision: 5),
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 50, width: 800, height: 600),
            contentInWindowPoints: SurfaceRect(x: 0, y: 20, width: 800, height: 580),
            contentInVideoPixels: SurfaceRect(x: 10, y: 0, width: 1600, height: 1160),
            videoSize: ViewportPixels(width: 1620, height: 1160)
        )
        for (x, y) in [(0.2, 0.3), (0.5, 0.9)] as [(Float, Float)] {
            let point = try #require(window.point(normalizedX: x, normalizedY: y))
            let place = try #require(
                InputSurfaceGeometry.window(window).cursorPlace(of: CGRect(x: point.x, y: point.y, width: 0, height: 0))
            )
            #expect(abs(place.left - x) < 0.0001)
            #expect(abs(place.top - y) < 0.0001)
        }
    }
}
