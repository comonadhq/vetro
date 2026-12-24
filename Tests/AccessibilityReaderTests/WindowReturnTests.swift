import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("Window Return")
struct WindowReturnTests {
    private static let main = area(1, CGRect(x: 0, y: 0, width: 1728, height: 1117))
    private static let phone = area(9, CGRect(x: 1728, y: 0, width: 640, height: 1138))
    private static let wide = DisplayArea(
        displayID: 9,
        uuid: phone.uuid,
        frame: CGRect(x: 1728, y: 0, width: 1138, height: 640),
        visible: CGRect(x: 1728, y: 25, width: 1138, height: 615)
    )
    private let session = UUID()

    @Test("A slow app keeps its record, and its window goes back in a later try [control:windows-return-slow]")
    func slowWindowGoesBackLater() async throws {
        let (port, arranger) = Self.start([1, 2])
        for id in [UInt32(1), 2] {
            #expect(try await arranger.arrange(request(.one(id), on: Self.phone)) == .done)
        }
        port.change(1) { $0.isSilent = true }
        arranger.claimWindows(of: session, on: 9)
        await arranger.returnClaimedWindows(of: session, areas: [Self.main, Self.phone])
        #expect(port.frame(2) == Self.frame(2))
        #expect(arranger.hasClaimedWindows(of: session))

        port.change(1) {
            $0.isSilent = false
            $0.frame = CGRect(x: 0, y: 39, width: 640, height: 1078)
        }
        await arranger.returnClaimedWindows(of: session, areas: [Self.main])
        #expect(port.frame(1) == Self.frame(1))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("Windows that macOS moves for a new display shape still go back [control:windows-return-shape]")
    func newShapeKeepsEachRecord() async throws {
        let (port, arranger) = Self.start([1, 2])
        #expect(try await arranger.arrange(request(.one(1), on: Self.phone)) == .done)
        #expect(try await arranger.arrange(request(.one(2), on: Self.phone)) == .done)
        #expect(arranger.keepForNewShape(of: session, on: 9) == .one(Self.id(2)))
        #expect(arranger.hasWindowsThatFollow(session))
        for id in [UInt32(1), 2] {
            port.change(id) { $0.frame = CGRect(x: 1728, y: 25, width: 640, height: 615) }
        }
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        #expect(try await arranger.arrange(request(.one(2), on: Self.wide)) == .done)
        await arranger.followDisplay(session)

        arranger.claimWindows(of: session)
        await arranger.returnClaimedWindows(of: session, areas: [Self.main, Self.wide])
        #expect(port.frame(1) == Self.frame(1))
        #expect(port.frame(2) == Self.frame(2))
    }

    @Test("A refused move on another display keeps the record of the first one [control:windows-return-refused]")
    func refusedMoveKeepsTheRecord() async throws {
        let (port, arranger) = Self.start([1, 2])
        #expect(try await arranger.arrange(request(.one(1), on: Self.phone)) == .done)
        port.change(2) { $0.minimum = CGSize(width: 1800, height: 80) }
        let two = try request(.two(1, 2), on: Self.main)
        #expect(await arranger.arrange(two) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == Self.phone.visible)

        arranger.claimWindows(of: session, on: 9)
        await arranger.returnClaimedWindows(of: session, areas: [Self.main, Self.phone])
        #expect(port.frame(1) == Self.frame(1))
    }

    @Test("A new shape during the wait writes no old frame and keeps the layout [control:windows-shape-race]")
    func newShapeDuringTheWait() async throws {
        let (port, arranger) = Self.start([1])
        let session = session
        let moved = CGRect(x: 1728, y: 25, width: 640, height: 615)
        port.onPause {
            #expect(arranger.keepForNewShape(of: session, on: 9) == .one(Self.id(1)))
            port.change(1) { $0.frame = moved }
        }
        #expect(try await arranger.arrange(request(.one(1), on: Self.phone)) == .done)
        #expect(port.frame(1) == moved)
    }

    @Test("A size that an app applies after its time limit does not lose the window")
    func lateSizeIsKnown() async throws {
        let (port, arranger) = Self.start([1])
        port.change(1) { $0.isSilent = true }
        let refused = try await arranger.arrange(request(.one(1), on: Self.phone))
        #expect(refused == .refused(.notResponding, windowID: 1))
        port.change(1) {
            $0.isSilent = false
            $0.frame = CGRect(origin: Self.frame(1).origin, size: Self.phone.visible.size)
        }
        arranger.claimWindows(of: session)
        await arranger.returnClaimedWindows(of: session, areas: [Self.main, Self.phone])
        #expect(port.frame(1) == Self.frame(1))
    }

    @Test("A window that a person moved stays, also when its display is gone [control:windows-return-person]")
    func personKeepsTheWindow() async throws {
        let (port, arranger) = Self.start([1])
        #expect(try await arranger.arrange(request(.one(1), on: Self.phone)) == .done)
        let chosen = CGRect(x: 77, y: 300, width: 640, height: 800)
        port.change(1) { $0.frame = chosen }
        arranger.claimWindows(of: session, on: 9)
        await arranger.returnClaimedWindows(of: session, areas: [Self.main])
        #expect(port.frame(1) == chosen)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("Only a window in front on the same display ends a layout, and a sheet does not [control:windows-layout]")
    func layoutLooksAtItsDisplay() async throws {
        let (port, arranger) = Self.start([1, 2, 3])
        #expect(try await arranger.arrange(request(.two(1, 2), on: Self.phone)) == .done)
        port.add(Self.window(8, process: 101, frame: CGRect(x: 1800, y: 100, width: 300, height: 200)))
        port.add(Self.window(9, process: 109, frame: CGRect(x: 10, y: 100, width: 300, height: 200)))
        #expect(arranger.layout(of: session, on: 9) == .two(1, 2))
        #expect(arranger.keepForNewShape(of: session, on: 9) == .two(Self.id(1), Self.id(2)))
        port.change(3) { $0.frame = CGRect(x: 1800, y: 100, width: 300, height: 200) }
        #expect(arranger.layout(of: session, on: 9) == .two(1, 2))
        port.bringToFront(3)
        #expect(arranger.layout(of: session, on: 9) == .none)
    }

    @Test("A window from Bring Here gets no layout again after a new shape")
    func bringHereIsNoLayout() async throws {
        let (_, arranger) = Self.start([1])
        #expect(try await arranger.arrange(request(.bringHere(1), on: Self.phone)) == .done)
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        #expect(arranger.hasWindowsThatFollow(session))
    }

    @Test("A window that cannot fill its place goes to the center of it [control:windows-center]")
    func limitedWindowIsCentered() async throws {
        let (port, arranger) = Self.start([1, 2])
        port.change(1) { $0.maximum = CGSize(width: 715, height: 10000) }
        #expect(try await arranger.arrange(request(.one(1), on: Self.main)) == .done)
        #expect(port.frame(1) == CGRect(x: 506, y: 25, width: 715, height: 1092))
        #expect(try await arranger.arrange(request(.two(1, 2), on: Self.main)) == .done)
        #expect(port.frame(1) == CGRect(x: 74, y: 25, width: 715, height: 1092))
    }

    @Test("A second window with a fixed size gets the center of the rest, or both go back")
    func fixedWindowGetsTheRest() async throws {
        let (port, arranger) = Self.start([1, 2])
        port.change(1) { $0.minimum = CGSize(width: 1100, height: 80) }
        port.change(2) { $0.canResize = false }
        #expect(try await arranger.arrange(request(.two(1, 2), on: Self.main)) == .done)
        #expect(port.frame(2) == CGRect(x: 1114, y: 346, width: 600, height: 450))
        port.change(1) { $0.minimum = CGSize(width: 1200, height: 80) }
        #expect(try await arranger.arrange(request(.two(1, 2), on: Self.main)) == .refused(.tooLarge, windowID: 2))
    }

    private enum Wanted {
        case one(UInt32)
        case two(UInt32, UInt32)
        case bringHere(UInt32)
    }

    private func request(_ wanted: Wanted, on area: DisplayArea) throws -> WindowRequest {
        let arrangement: WindowArrangement = switch wanted {
        case let .one(id): .one(Self.id(id))
        case let .two(first, second): .two(Self.id(first), Self.id(second))
        case let .bringHere(id): .bringHere(Self.id(id))
        }
        return WindowRequest(
            sessionID: session,
            arrangement: arrangement,
            area: area,
            areas: [Self.main, area.displayID == 1 ? Self.phone : area],
            mayWrite: { true }
        )
    }

    private static func start(_ ids: [UInt32]) -> (FakeWindows, WindowArranger) {
        let port = FakeWindows(ids.map { window($0, process: 100 + Int32($0), frame: frame($0)) })
        return (port, WindowArranger(port: port))
    }

    private static func id(_ id: UInt32) -> WindowIdentity {
        guard let identity = try? WindowIdentity(windowID: id, ownerPID: 100 + Int32(id), catalogRevision: 1) else {
            preconditionFailure("The sample identity is not valid")
        }
        return identity
    }

    private static func window(_ id: UInt32, process: Int32, frame: CGRect) -> FakeWindows.Window {
        FakeWindows.Window(id: id, processID: process, title: "Window \(id)", frame: frame)
    }

    private static func frame(_ id: UInt32) -> CGRect {
        CGRect(x: 40 * CGFloat(id), y: 100, width: 600, height: 450)
    }

    private static func area(_ id: UInt32, _ frame: CGRect) -> DisplayArea {
        DisplayArea(
            displayID: id,
            uuid: UUID(),
            frame: frame,
            visible: CGRect(x: frame.minX, y: frame.minY + 25, width: frame.width, height: frame.height - 25)
        )
    }
}
