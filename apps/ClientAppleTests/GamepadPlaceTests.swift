import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The gamepad on each screen")
struct GamepadPlaceTests {
    struct Screen: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        let safeArea: EdgeInsets
        var crease: CGRect?
        var isPad = false
        let coversPicture: Bool

        var testDescription: String {
            name
        }
    }

    static let screens = [
        Screen(
            name: "iPhone on its side",
            size: CGSize(width: 874, height: 402),
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            coversPicture: true
        ),
        Screen(
            name: "iPhone upright",
            size: CGSize(width: 402, height: 874),
            safeArea: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            coversPicture: false
        ),
        Screen(
            name: "iPad on its side",
            size: CGSize(width: 1210, height: 834),
            safeArea: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            coversPicture: true
        ),
        Screen(
            name: "iPad upright",
            size: CGSize(width: 834, height: 1210),
            safeArea: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            coversPicture: false
        ),
        Screen(
            name: "half of an iPad",
            size: CGSize(width: 600, height: 834),
            safeArea: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            coversPicture: false
        ),
        Screen(
            name: "iPhone SE on its side",
            size: CGSize(width: 667, height: 375),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0),
            coversPicture: true
        ),
        Screen(
            name: "iPhone SE upright",
            size: CGSize(width: 375, height: 667),
            safeArea: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0),
            coversPicture: false
        ),
        Screen(
            name: "half-open fold",
            size: CGSize(width: 900, height: 860),
            safeArea: EdgeInsets(top: 40, leading: 0, bottom: 21, trailing: 0),
            crease: CGRect(x: 0, y: 418, width: 900, height: 24),
            coversPicture: false
        )
    ]

    @Test(
        "The controls stay off the crease, the tool button and the gesture edge [control:gamepad-screens]",
        arguments: screens,
        [1.0, 1.6]
    )
    func controlsFitTheScreen(screen: Screen, pictureAspect: CGFloat) {
        let snapshot = FoldGeometrySnapshot(
            containerSize: screen.size,
            safeArea: screen.safeArea,
            observation: FoldObservation(
                hingePosture: screen.crease == nil ? .unavailable : .partiallyOpen,
                hingeAngleDegrees: screen.crease.map { _ in 110 },
                divisionRegion: screen.crease.map { FoldDivisionRegion(frame: $0, isActive: true) }
            ),
            view: .split,
            isKeyboardShown: true,
            isPad: screen.isPad,
            pictureAspect: pictureAspect,
            showsShortcutBar: true
        ).playing(hasGamepad: true)
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        #expect((layout.pose == .full) == screen.coversPicture)
        #expect(layout.keyboard == nil)
        #expect(layout.shortcutBarFrame == nil)
        #expect(FoldGeometryAdapter.topRow(of: layout, snapshot: snapshot) == (screen.coversPicture ? 52 : 0))

        let area = FoldGeometryAdapter.gamepadArea(of: layout, snapshot: snapshot)
        let tool = FoldGeometryAdapter.toolButtonFrame(for: layout, snapshot: snapshot)
        let gamepad = GamepadLayout(area: area, reserved: [tool])
        #expect(gamepad.closest >= 6)
        let list = FoldGeometryAdapter.toolListFrame(
            for: FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot),
            snapshot: snapshot
        )
        #expect(list.width >= screen.size.width / 2 - 40)
        for (control, frame) in gamepad.frames {
            #expect(frame.maxY <= screen.size.height - screen.safeArea.bottom, "\(control)")
            #expect(frame.minX >= max(screen.safeArea.leading, 16), "\(control)")
            #expect(frame.maxX <= screen.size.width - max(screen.safeArea.trailing, 16), "\(control)")
            #expect(frame.gap(to: tool) >= gamepad.closest, "\(control)")
            #expect(!frame.intersects(screen.crease ?? .null), "\(control)")
            #expect(screen.coversPicture || !frame.intersects(layout.videoFrame), "\(control)")
        }
    }
}
