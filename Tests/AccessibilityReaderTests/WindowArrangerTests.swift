import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader

@Suite("Window Arranger")
struct WindowArrangerTests {
    private static let main = area(1, CGRect(x: 0, y: 0, width: 1728, height: 1117), top: 39)
    private static let above = area(2, CGRect(x: -701, y: -1890, width: 3360, height: 1890), top: 0)
    private static let phone = area(9, CGRect(x: 1728, y: 0, width: 640, height: 1138), top: 25)
    private static let areas = [main, above, phone]
    private let session = UUID()

    @Test("One fills the free part of the display and puts the window in front [control:windows-one]")
    func oneFillsTheDisplay() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(2)))) == .done)
        #expect(port.frame(2) == Self.main.visible)
        #expect(port.frame(1) == Self.frame(x: 10))
        #expect(port.effects == [
            .size(2, Self.main.visible.size),
            .position(2, Self.main.visible.origin),
            .raise(2)
        ])
        #expect(arranger.layout(of: session, on: Self.main.displayID) == .one(2))
        #expect(arranger.layout(of: session, on: Self.phone.displayID) == .none)
        port.change(2) { $0.frame.origin.x += 5 }
        #expect(arranger.layout(of: session, on: Self.main.displayID) == .none)
    }

    @Test("Two share the display with no gap, and the first one is in front [control:windows-two]")
    func twoShareTheDisplay() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500, process: 8)])
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.two(id(1), id(2, process: 8)))) == .done)
        #expect(port.frame(1) == CGRect(x: 0, y: 39, width: 864, height: 1078))
        #expect(port.frame(2) == CGRect(x: 864, y: 39, width: 864, height: 1078))
        #expect(port.effects.suffix(2) == [.raise(2), .raise(1)])

        #expect(try await arranger.arrange(request(.two(id(1), id(2, process: 8)), on: Self.phone)) == .done)
        #expect(port.frame(1) == CGRect(x: 1728, y: 25, width: 640, height: 556))
        #expect(port.frame(2) == CGRect(x: 1728, y: 581, width: 640, height: 557))
    }

    @Test("Bring Here keeps the size and the place, or makes the window smaller to fit [control:windows-bring]")
    func bringHere() async throws {
        let far = CGRect(x: -701, y: -1890, width: 400, height: 300)
        let port = Self.mac([FakeWindows.Window(id: 1, processID: 7, title: "A", frame: far)])
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.bringHere(id(1)))) == .done)
        #expect(port.frame(1) == CGRect(x: 0, y: 39, width: 400, height: 300))
        port.change(1) { $0.frame = CGRect(x: 659, y: -1390, width: 2000, height: 1390) }
        #expect(try await arranger.arrange(request(.bringHere(id(1)), on: Self.phone)) == .done)
        #expect(port.frame(1) == Self.phone.visible)
    }

    @Test("When the second window does not fit, both go back as before the tap [control:windows-put-back]")
    func tooLargePutsBack() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        let large = CGRect(x: 500, y: 100, width: 900, height: 450)
        port.change(2) {
            $0.minimum = CGSize(width: 900, height: 80)
            $0.frame = large
        }
        let arranger = WindowArranger(port: port)
        let outcome = try await arranger.arrange(request(.two(id(1), id(2)), on: Self.phone))
        #expect(outcome == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == Self.frame(x: 10))
        #expect(port.frame(2) == large)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
        #expect(!port.effects.contains(.raise(1)))
    }

    @Test("When the first window needs more than half, the second one gets the rest")
    func secondGetsTheRest() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        port.change(1) { $0.minimum = CGSize(width: 1200, height: 80) }
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.two(id(1), id(2)))) == .done)
        #expect(port.frame(1)?.width == 1200)
        #expect(port.frame(2) == CGRect(x: 1200, y: 39, width: 528, height: 1078))
    }

    @Test("A refusal names its window and reason, and nothing moves [control:windows-refusal]", arguments: [
        (WindowFailure.notAllowed, WindowRefusal.notAllowed),
        (.noAnswer, .notResponding),
        (.gone, .windowGone),
        (.refused, .cannotMove)
    ])
    func refusals(failure: WindowFailure, refusal: WindowRefusal) async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500, process: 8)])
        port.change(2) { $0.failure = failure }
        let arranger = WindowArranger(port: port)
        let outcome = try await arranger.arrange(request(.two(id(1), id(2, process: 8))))
        #expect(outcome == .refused(refusal, windowID: 2))
        #expect(port.effects.isEmpty)
    }

    @Test("A closed window, an immovable window and a full screen window do not move")
    func immovableWindows() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500, process: 8)])
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(5)))) == .refused(.windowGone, windowID: 5))
        port.change(1) { $0.canMove = false }
        #expect(try await arranger.arrange(request(.one(id(1)))) == .refused(.cannotMove, windowID: 1))
        port.change(2) {
            $0.isFullScreen = true
            $0.frame = Self.main.frame
        }
        let both = try WindowArrangement.two(id(2, process: 8), id(1))
        #expect(await arranger.arrange(request(both)) == .refused(.cannotMove, windowID: 2))
        #expect(try await arranger.arrange(request(.one(id(2, process: 8)))) == .done)
        #expect(port.effects == [.raise(2)])
    }

    @Test("A window with a fixed size goes to the center of its place")
    func fixedSizeIsCentered() async throws {
        let port = Self.mac([window(1, x: 10)])
        port.change(1) { $0.canResize = false }
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(1)))) == .done)
        #expect(port.frame(1) == CGRect(x: 564, y: 353, width: 600, height: 450))
        #expect(port.effects.first == .position(1, CGPoint(x: 564, y: 353)))
    }

    @Test("Two equal windows are told apart by the point where one shows, and never guessed [control:windows-match]")
    func equalWindows() async throws {
        let port = Self.mac([window(1, x: 10, title: "Same"), window(2, x: 10, title: "Same")])
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(2)))) == .refused(.cannotMove, windowID: 2))
        #expect(port.effects.isEmpty)
        #expect(try await arranger.arrange(request(.one(id(1)))) == .done)
        #expect(port.frame(2) == Self.frame(x: 10))

        let named = Self.mac([window(1, x: 10, title: "A"), window(2, x: 10, title: "B")])
        #expect(try await WindowArranger(port: named).arrange(request(.one(id(2)))) == .done)
        #expect(named.frame(2) == Self.main.visible)
        #expect(named.frame(1) == Self.frame(x: 10))

        let covered = Self.mac([window(1, x: 10, title: "Same"), window(2, x: 10, title: "Same")])
        covered.change(1) { $0.isSheet = true }
        #expect(try await WindowArranger(port: covered).arrange(request(.one(id(2)))) == .done)
    }

    @Test("When macOS moves a window back, the Mac writes one more time and then gives up")
    func windowGoesBack() async throws {
        let port = Self.mac([window(1, x: 10)])
        port.change(1) { $0.goesBackOnce = Self.frame(x: 10) }
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(1)))) == .done)
        #expect(port.frame(1) == Self.main.visible)
    }

    @Test("A late answer that still worked is a success, and the enhanced mode of the app comes back")
    func lateAnswer() async throws {
        let port = Self.mac([window(1, x: 10)])
        port.change(1) { $0.answersLate = true }
        port.enhance(7)
        let arranger = WindowArranger(port: port)
        #expect(try await arranger.arrange(request(.one(id(1)))) == .done)
        #expect(port.effects.first == .enhanced(false))
        #expect(port.effects.dropLast().last == .enhanced(true))
    }

    @Test("Lost control between two windows stops the second one [control:windows-lost-control]")
    func lostControl() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        let mayWrite = Mutex(true)
        port.onWrite { count in
            if count == 2 {
                mayWrite.withLock { $0 = false }
            }
        }
        let arranger = WindowArranger(port: port)
        let request = try request(.two(id(1), id(2))) { mayWrite.withLock(\.self) }
        #expect(await arranger.arrange(request) == .blocked(.viewOnly))
        #expect(port.frame(2) == Self.frame(x: 500))
        #expect(arranger.sessionsWithMovedWindows == [session])
    }

    @Test("Control that goes away in the wait puts no window in front")
    func lostControlBeforeTheFront() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        let mayWrite = Mutex(true)
        port.onPause { mayWrite.withLock { $0 = false } }
        let arranger = WindowArranger(port: port)
        let request = try request(.one(id(2))) { mayWrite.withLock(\.self) }
        #expect(await arranger.arrange(request) == .blocked(.viewOnly))
        #expect(!port.effects.contains(.raise(2)))
        #expect(arranger.sessionsWithMovedWindows == [session])
    }

    @Test("The end of the Session returns each window that nobody moved [control:windows-return]")
    func returnsWindows() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500), window(3, x: 900)])
        let arranger = WindowArranger(port: port)
        _ = try await arranger.arrange(request(.two(id(1), id(2))))
        _ = try await arranger.arrange(request(.one(id(1))))
        _ = try await arranger.arrange(request(.bringHere(id(3)), on: Self.phone))
        port.change(2) { $0.frame = Self.frame(x: 77) }
        let before = port.effects.count
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        let order = port.effects.dropFirst(before).compactMap { effect in
            if case let .position(id, _) = effect { id } else { nil }
        }
        #expect(order.first == 3)
        #expect(order.contains(1))
        #expect(port.frame(1) == Self.frame(x: 10))
        #expect(port.frame(2) == Self.frame(x: 77))
        #expect(port.frame(3) == Self.frame(x: 900))
        let count = port.effects.count
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.effects.count == count)
    }

    @Test("Only the windows of one display go back before it goes away, and a display that moved takes its windows")
    func returnsFromOneDisplay() async throws {
        let port = Self.mac([window(1, x: 10), window(2, x: 500)])
        let arranger = WindowArranger(port: port)
        _ = try await arranger.arrange(request(.one(id(1))))
        _ = try await arranger.arrange(request(.bringHere(id(2)), on: Self.phone))
        arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(2) == Self.frame(x: 500))
        #expect(port.frame(1) == Self.main.visible)

        let shifted = DisplayArea(
            displayID: 1,
            uuid: Self.main.uuid,
            frame: Self.main.frame.offsetBy(dx: 100, dy: 0),
            visible: Self.main.visible.offsetBy(dx: 100, dy: 0)
        )
        port.displays = [shifted]
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == Self.frame(x: 110))
    }

    @Test("A display that goes away during a move gets no window back")
    func returnDuringAMove() async throws {
        let port = Self.mac([window(1, x: 10)])
        let arranger = WindowArranger(port: port)
        let session = session
        port.onPause {
            arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
            await arranger.returnClaimedWindows(of: session)
        }
        #expect(try await arranger.arrange(request(.one(id(1)), on: Self.phone)) == .displayGone)
        #expect(port.frame(1) == Self.frame(x: 10))
        #expect(arranger.layout(of: session, on: Self.phone.displayID) == .none)
    }

    @Test("The list leaves out a sheet, and keeps each window of an app that gives no answer [control:windows-list]")
    func listLeavesOutSheets() async {
        let port = Self.mac([
            window(1, x: 60), window(2, x: 10), window(3, x: 10, process: 8), window(4, x: 40, process: 8)
        ])
        port.change(1) { $0.isSheet = true }
        port.change(3) { $0.failure = .noAnswer }
        #expect(await WindowArranger(port: port).listedWindows().map(\.windowID) == [2, 3, 4])
    }

    private func request(
        _ arrangement: WindowArrangement,
        on area: DisplayArea = Self.main,
        mayWrite: @escaping @Sendable () -> Bool = { true }
    ) -> WindowRequest {
        WindowRequest(
            sessionID: session,
            arrangement: arrangement,
            displayID: area.displayID,
            mayWrite: mayWrite
        )
    }

    private func id(_ window: UInt32, process: Int32 = 7) throws -> WindowIdentity {
        try WindowIdentity(windowID: window, ownerPID: process, catalogRevision: 1)
    }

    private func window(
        _ id: UInt32,
        x: CGFloat,
        process: Int32 = 7,
        title: String? = nil
    ) -> FakeWindows.Window {
        FakeWindows.Window(id: id, processID: process, title: title ?? "Window \(id)", frame: Self.frame(x: x))
    }

    private static func mac(_ windows: [FakeWindows.Window]) -> FakeWindows {
        FakeWindows(windows, displays: areas)
    }

    private static func frame(x: CGFloat) -> CGRect {
        CGRect(x: x, y: 100, width: 600, height: 450)
    }

    private static func area(_ id: UInt32, _ frame: CGRect, top: CGFloat) -> DisplayArea {
        DisplayArea(
            displayID: id,
            uuid: UUID(),
            frame: frame,
            visible: CGRect(x: frame.minX, y: frame.minY + top, width: frame.width, height: frame.height - top)
        )
    }
}
