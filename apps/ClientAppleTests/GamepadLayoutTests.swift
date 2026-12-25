import CoreGraphics
import Testing
@testable import VetroClient

@Suite("The places of the gamepad controls")
struct GamepadLayoutTests {
    struct Screen: CustomTestStringConvertible {
        let name: String
        let area: CGRect
        let shape: GamepadLayout.Shape

        var testDescription: String {
            name
        }
    }

    static let screens = [
        Screen(name: "iPhone 18 Pro", area: CGRect(x: 62, y: 0, width: 750, height: 381), shape: .wide),
        Screen(name: "small iPhone", area: CGRect(x: 50, y: 0, width: 712, height: 354), shape: .wide),
        Screen(name: "large iPhone", area: CGRect(x: 62, y: 0, width: 832, height: 419), shape: .wide),
        Screen(name: "iPad", area: CGRect(x: 16, y: 32, width: 1178, height: 782), shape: .wide),
        Screen(name: "large iPad", area: CGRect(x: 16, y: 32, width: 1344, height: 980), shape: .wide),
        Screen(name: "iPad upright", area: CGRect(x: 16, y: 540, width: 802, height: 650), shape: .wide),
        Screen(name: "open fold, lower half", area: CGRect(x: 16, y: 400, width: 700, height: 366), shape: .wide),
        Screen(name: "iPhone 18 Pro upright", area: CGRect(x: 16, y: 313, width: 370, height: 527), shape: .tall),
        Screen(name: "small iPhone upright", area: CGRect(x: 16, y: 284, width: 343, height: 494), shape: .tall),
        Screen(name: "iPad, half of the screen", area: CGRect(x: 16, y: 334, width: 568, height: 480), shape: .wide),
        Screen(name: "iPhone with a large zoom", area: CGRect(x: 48, y: 0, width: 597, height: 303), shape: .wide),
        Screen(name: "iPhone SE", area: CGRect(x: 16, y: 0, width: 635, height: 375), shape: .wide),
        Screen(name: "iPhone SE upright", area: CGRect(x: 16, y: 235, width: 343, height: 432), shape: .tall)
    ]

    @Test("Each control has its own place inside the safe area [control:gamepad-layout]", arguments: screens)
    func controlsHaveTheirOwnPlace(screen: Screen) {
        let tool = CGRect(x: screen.area.midX - 26, y: screen.area.maxY - 64, width: 52, height: 52)
        let layout = GamepadLayout(area: screen.area, reserved: [tool])
        #expect(layout.shape == screen.shape)
        #expect(layout.frames.count == GamepadControl.allCases.count)
        for (control, frame) in layout.frames {
            #expect(screen.area.contains(frame), "\(control)")
            #expect(min(frame.width, frame.height) >= 44, "\(control)")
            #expect(frame.gap(to: tool) >= layout.closest, "\(control)")
            #expect(frame.gap(to: layout.topBarFrame) >= layout.closest, "\(control)")
            for (other, place) in layout.frames where other != control {
                #expect(frame.gap(to: place) >= layout.closest, "\(control) and \(other)")
            }
        }
        #expect(layout.closest >= 6)

        var moved = layout
        moved.move(.leftStick, by: CGSize(width: -3, height: 2))
        #expect(moved.moves == [.leftStick: CGSize(width: -3, height: 2)])
        #expect(GamepadLayout(area: screen.area, reserved: [tool], moves: [layout.shape: moved.moves]) == moved)
        #expect(layout.frames.values.allSatisfy { !$0.intersects(layout.movingBarFrame) })
        #expect(layout.shape == .tall || layout.movingBarFrame.minY >= screen.area.minY)
    }

    @Test("On an iPhone, each thumb reaches its controls [control:gamepad-reach]")
    func thumbsReachTheirControls() {
        let area = Self.screens[0].area
        let layout = GamepadLayout(area: area)
        let rests = [
            CGPoint(x: area.minX + 112, y: area.height * 0.66),
            CGPoint(x: area.maxX - 112, y: area.height * 0.66)
        ]
        let pointsPerMillimeter = 6.04
        for (control, frame) in layout.frames where ![.menu, .options].contains(control) {
            let reach = rests.map(frame.distance).min().map { $0 / pointsPerMillimeter } ?? .infinity
            #expect(reach <= 28, "\(control)")
        }
    }

    @Test("A person moves a control, but not over another one or out of the area [control:gamepad-move]")
    func controlMoves() {
        let area = Self.screens[0].area
        var layout = GamepadLayout(area: area)
        let start = layout.frame(of: .a)
        layout.move(.a, by: CGSize(width: -40, height: 10))
        #expect(layout.frame(of: .a) == start.offsetBy(dx: -40, dy: 10))
        #expect(layout.moves == [.a: CGSize(width: -40, height: 10)])
        layout.move(.a, by: CGSize(width: -60, height: 0))
        #expect(layout.frame(of: .a) == start.offsetBy(dx: -40, dy: 10))
        layout.move(.leftStick, by: CGSize(width: -500, height: 500))
        #expect(layout.frame(of: .leftStick).minX == area.minX)
        #expect(layout.frame(of: .leftStick).maxY == area.maxY)

        let moves: GamepadLayout.Moves = [.wide: [.a: CGSize(width: -40, height: 10)]]
        #expect(GamepadLayout(area: area, moves: moves).frame(of: .a) == start.offsetBy(dx: -40, dy: 10))
        #expect(GamepadLayout(area: Self.screens[7].area, moves: moves) == GamepadLayout(area: Self.screens[7].area))
        let wrong: GamepadLayout.Moves = [.wide: [.a: CGSize(width: -158, height: 0)]]
        #expect(GamepadLayout(area: area, moves: wrong) == GamepadLayout(area: area))
    }

    @Test("A touch between two controls takes the nearer one [control:gamepad-hit]")
    func touchTakesTheNearerControl() {
        let layout = GamepadLayout(area: Self.screens[0].area)
        for (control, frame) in layout.frames {
            #expect(layout.control(at: CGPoint(x: frame.midX, y: frame.midY)) == control)
            #expect(layout.control(at: CGPoint(x: frame.midX, y: frame.minY - 3)) == control)
        }
        let corner = CGPoint(x: layout.area.maxX - 122, y: layout.area.maxY - 92)
        #expect(layout.control(at: CGPoint(x: corner.x + 2, y: corner.y + 2)) == .a)
        #expect(layout.control(at: CGPoint(x: corner.x - 2, y: corner.y - 2)) == .x)
        #expect(layout.control(at: CGPoint(x: layout.area.midX, y: layout.area.midY)) == nil)
    }
}
