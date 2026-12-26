import CoreProtocol
import Foundation
@testable import AccessibilityReader

enum WindowSample {
    enum Wanted {
        case one(UInt32)
        case two(UInt32, UInt32)
        case bringHere(UInt32)
    }

    static let main = area(1, CGRect(x: 0, y: 0, width: 1728, height: 1117))
    static let smallMain = area(1, CGRect(x: 0, y: 0, width: 1024, height: 665), uuid: main.uuid)
    static let desk = area(2, CGRect(x: -1920, y: 0, width: 1920, height: 1080))
    static let phone = area(9, CGRect(x: 1728, y: 0, width: 640, height: 1138))
    static let wide = area(9, CGRect(x: 1728, y: 0, width: 1138, height: 640), uuid: phone.uuid)

    static func start(_ ids: [UInt32]) -> (FakeWindows, WindowArranger) {
        let windows = ids.map { window($0, process: 100 + Int32($0), frame: frame($0)) }
        let port = FakeWindows(windows, displays: [main, phone])
        return (port, WindowArranger(port: port))
    }

    static func request(_ wanted: Wanted, on area: DisplayArea, of session: UUID) throws -> WindowRequest {
        let arrangement: WindowArrangement = switch wanted {
        case let .one(id): .one(self.id(id))
        case let .two(first, second): .two(id(first), id(second))
        case let .bringHere(id): .bringHere(self.id(id))
        }
        return WindowRequest(
            sessionID: session,
            arrangement: arrangement,
            displayID: area.displayID,
            mayWrite: { true }
        )
    }

    static func id(_ id: UInt32) -> WindowIdentity {
        guard let identity = try? WindowIdentity(windowID: id, ownerPID: 100 + Int32(id), catalogRevision: 1) else {
            preconditionFailure("The sample identity is not valid")
        }
        return identity
    }

    static func window(_ id: UInt32, process: Int32, frame: CGRect) -> FakeWindows.Window {
        FakeWindows.Window(id: id, processID: process, title: "Window \(id)", frame: frame)
    }

    static func frame(_ id: UInt32) -> CGRect {
        CGRect(x: 40 * CGFloat(id), y: 100, width: 600, height: 450)
    }

    static func area(_ id: UInt32, _ frame: CGRect, uuid: UUID = UUID()) -> DisplayArea {
        DisplayArea(
            displayID: id,
            uuid: uuid,
            frame: frame,
            visible: CGRect(x: frame.minX, y: frame.minY + 25, width: frame.width, height: frame.height - 25)
        )
    }
}
