import CoreProtocol
import Foundation
import Testing
@testable import InputEngine

@Suite("Picture Frame Tests")
struct PictureFrameTests {
    @Test("A place on a display and in a window gives its frame in the picture [control:ask-picture-frame]")
    func placeGivesItsFrame() throws {
        let token = try SurfaceToken(sessionID: UUID(), revision: 1)
        let display = InputSurfaceGeometry.display(
            surface: token, id: 2, bounds: DisplayBounds(originX: 1000, originY: -200, width: 1000, height: 500)
        )
        #expect(try display.pictureFrame(x: 1500, y: 50, width: 100, height: 50) == PictureFrame(
            x: 32767, y: 32767, width: 6554, height: 6554
        ))
        #expect(display.pictureFrame(x: 990, y: 0, width: 20, height: 20) == nil)
        #expect(display.pictureFrame(x: 1990, y: 0, width: 20, height: 20) == nil)

        let window = try window(token)
        let frame = try #require(window.pictureFrame(x: 300, y: 200, width: 100, height: 50))
        #expect(frame.x == 32767)
        #expect(frame.y == 32767)
        #expect(window.pictureFrame(x: 90, y: 200, width: 20, height: 20) == nil)
    }

    @Test("A control in another window is not in the picture of one window [control:ask-shown-window]")
    func controlOfAnotherWindowIsNotShown() throws {
        let window = try window(SurfaceToken(sessionID: UUID(), revision: 1))
        for (answer, isShown) in [(WindowInputValidation.valid, true), (.occluded, false), (.geometryChanged, false)] {
            let picture = ShownPicture(geometry: window, checker: PlaceChecker(answer: answer))
            #expect((picture.frame(x: 300, y: 200, width: 100, height: 50) != nil) == isShown)
            #expect(picture.shows(x: 350, y: 225) == isShown)
        }
    }

    private func window(_ token: SurfaceToken) throws -> InputSurfaceGeometry {
        try .window(WindowInputGeometry(
            identity: WindowIdentity(windowID: 7, ownerPID: 8, catalogRevision: 1),
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 400, height: 200),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 400, height: 200),
            contentInVideoPixels: SurfaceRect(x: 0, y: 100, width: 800, height: 400),
            videoSize: ViewportPixels(width: 800, height: 600)
        ))
    }
}

private struct PlaceChecker: LiveWindowGeometryChecking {
    let answer: WindowInputValidation

    func currentPointerLocation() -> GlobalPointerPoint? {
        nil
    }

    func validateWindow(_: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation {
        if case .pointer = target { answer } else { .valid }
    }
}
