import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("Window Reach")
struct WindowReachTests {
    private static let low = CGRect(x: 40, y: 600, width: 600, height: 450)
    private static let lowOnPhone = CGRect(x: 1729, y: 618, width: 600, height: 450)
    private static let insideWide = CGRect(x: 1729, y: 190, width: 600, height: 450)
    private let session = UUID()

    @Test("A title bar outside of all displays moves to the nearest one [control:windows-reachable]", arguments: [
        (CGRect(x: 100, y: 100, width: 600, height: 450), CGRect(x: 100, y: 100, width: 600, height: 450)),
        (CGRect(x: 1800, y: 500, width: 600, height: 450), CGRect(x: 1800, y: 500, width: 600, height: 450)),
        (CGRect(x: 1747, y: 900, width: 600, height: 450), CGRect(x: 1128, y: 667, width: 600, height: 450)),
        (CGRect(x: 1800, y: 620, width: 600, height: 450), CGRect(x: 1800, y: 190, width: 600, height: 450)),
        (CGRect(x: 5000, y: 0, width: 3000, height: 2000), CGRect(x: 1728, y: 25, width: 1138, height: 615))
    ])
    func reachableFrames(frame: CGRect, place: CGRect) {
        #expect(WindowPlacement.reachable(frame, in: [WindowSample.main, WindowSample.wide]) == place)
        #expect(WindowPlacement.reachable(frame, in: []) == frame)
    }

    @Test("A new shape between the size and the place gets a place for that shape [control:windows-live-area]")
    func newShapeDuringTheWrite() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.frame = Self.low }
        port.onWrite { count in
            if count == 1 {
                port.displays = [WindowSample.main, WindowSample.wide]
            }
        }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        #expect(port.frame(1) == CGRect(x: 1747, y: 172, width: 600, height: 450))
    }

    @Test("Bring Here runs again for a new shape before its window has a record [control:windows-bring-shape]")
    func openBringHereRunsAgain() async throws {
        let (port, arranger) = WindowSample.start([1])
        let session = session
        port.onDisplayRead {
            #expect(arranger.keepForNewShape(of: session, on: 9) == .bringHere(WindowSample.id(1)))
        }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
    }

    @Test("Bring Here moves nothing when its display starts to go away [control:windows-bring-ending]")
    func endingDisplayGetsNoWindow() async throws {
        let (port, arranger) = WindowSample.start([1])
        let session = session
        port.onDisplayRead {
            arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
        }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .displayGone)
        #expect(port.effects.isEmpty)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A display that gets smaller after the move keeps the window inside [control:windows-final-check]")
    func smallerDisplayAfterTheMove() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.frame = Self.low }
        port.onPause {
            #expect(port.frame(1) == Self.lowOnPhone)
            port.displays = [WindowSample.main, WindowSample.wide]
        }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        #expect(port.frame(1) == Self.insideWide)
    }

    @Test("A window that a new shape leaves outside of all displays comes inside [control:windows-follow-check]")
    func newShapeLeavesTheWindowOutside() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.frame = Self.low }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        port.displays = [WindowSample.main, WindowSample.wide]
        await arranger.followDisplay(session) { true }
        #expect(port.frame(1) == Self.insideWide)

        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == Self.low)
    }

    @Test("A window that a person moved on the phone display follows a new shape [control:windows-follow-moved]")
    func newShapeLooksAtTheMovedWindow() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        #expect(try await arranger.arrange(request(.bringHere(2))) == .done)
        let edge = CGRect(x: -300, y: 300, width: 600, height: 450)
        port.change(1) { $0.frame = Self.lowOnPhone }
        port.change(2) { $0.frame = edge }
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        port.displays = [WindowSample.main, WindowSample.wide]
        await arranger.followDisplay(session) { true }
        #expect(port.frame(1) == Self.insideWide)
        #expect(port.frame(2) == edge)
    }

    @Test("A display that goes away between two windows puts both back [control:windows-display-gone]")
    func displayGoesDuringTheMove() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        port.onWrite { count in
            if count == 2 {
                port.displays = [WindowSample.main]
            }
        }
        #expect(try await arranger.arrange(request(.two(1, 2))) == .displayGone)
        #expect(port.frame(1) == WindowSample.frame(1))
        #expect(port.frame(2) == WindowSample.frame(2))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A return fits a smaller display, else the place is exact [control:windows-return-smaller]", arguments: [
        (CGRect(x: 1100, y: 600, width: 600, height: 450), CGRect(x: 424, y: 215, width: 600, height: 450)),
        (CGRect(x: 300, y: 200, width: 1100, height: 700), CGRect(x: 0, y: 25, width: 1024, height: 640))
    ])
    func returnsInsideTheSmallerDisplay(first: CGRect, place: CGRect) async throws {
        for (display, expected) in [(WindowSample.smallMain, place), (WindowSample.main, first)] {
            let (port, arranger) = WindowSample.start([1])
            port.change(1) { $0.frame = first }
            #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
            arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
            port.displays = [display, WindowSample.phone]
            await arranger.returnClaimedWindows(of: session)
            #expect(port.frame(1) == expected)
            #expect(arranger.sessionsWithMovedWindows.isEmpty)
        }
    }

    @Test("A window returns above a Dock that shows now")
    func returnsAboveTheDock() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.frame = CGRect(x: 1100, y: 600, width: 600, height: 450) }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        let withDock = DisplayArea(
            displayID: WindowSample.main.displayID,
            uuid: WindowSample.main.uuid,
            frame: WindowSample.main.frame,
            visible: CGRect(x: 0, y: 25, width: 1728, height: 1012)
        )
        port.displays = [withDock, WindowSample.phone]
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == CGRect(x: 1100, y: 587, width: 600, height: 450))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A return shows the title bar when its display is gone [control:windows-return-title-bar]", arguments: [
        (CGRect(x: 300, y: -100, width: 600, height: 800), CGRect(x: 300, y: 25, width: 600, height: 800)),
        (CGRect(x: -300, y: 300, width: 600, height: 450), CGRect(x: -300, y: 300, width: 600, height: 450))
    ])
    func returnsWithItsTitleBar(first: CGRect, place: CGRect) async throws {
        let above = WindowSample.area(2, CGRect(x: 0, y: -1080, width: 1728, height: 1080))
        for (displays, expected) in [
            ([WindowSample.main, above, WindowSample.phone], first),
            ([WindowSample.main, WindowSample.phone], place)
        ] {
            let (port, arranger) = WindowSample.start([1])
            port.displays = [WindowSample.main, above, WindowSample.phone]
            port.change(1) { $0.frame = first }
            #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
            arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
            port.displays = displays
            await arranger.returnClaimedWindows(of: session)
            #expect(port.frame(1) == expected)
            #expect(arranger.sessionsWithMovedWindows.isEmpty)
        }
    }

    @Test("A display that gets smaller during the return keeps the window inside [control:windows-return-check]")
    func smallerDisplayDuringTheReturn() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.frame = CGRect(x: 1100, y: 600, width: 600, height: 450) }
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        port.onWrite { _ in port.displays = [WindowSample.smallMain, WindowSample.phone] }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == CGRect(x: 424, y: 215, width: 600, height: 450))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A refused move puts a window inside its smaller display [control:windows-put-back-smaller]")
    func putsBackInsideTheSmallerDisplay() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        port.change(1) { $0.frame = CGRect(x: 1100, y: 600, width: 600, height: 450) }
        port.change(2) { $0.minimum = CGSize(width: 900, height: 80) }
        port.onWrite { count in
            if count == 3 {
                port.displays = [WindowSample.smallMain, WindowSample.phone]
            }
        }
        #expect(try await arranger.arrange(request(.two(1, 2))) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == CGRect(x: 424, y: 215, width: 600, height: 450))
        #expect(arranger.sessionsWithMovedWindows == [session])
    }

    @Test("A display that gets smaller while a window goes back keeps it inside [control:windows-put-back-race]")
    func smallerDisplayDuringThePutBack() async throws {
        let first = CGRect(x: 1100, y: 600, width: 600, height: 450)
        let (port, arranger) = WindowSample.start([1, 2])
        port.change(1) { $0.frame = first }
        port.change(2) { $0.minimum = CGSize(width: 900, height: 80) }
        port.onWrite { count in
            if count > 2, port.frame(1)?.size == first.size {
                port.displays = [WindowSample.smallMain, WindowSample.phone]
            }
        }
        #expect(try await arranger.arrange(request(.two(1, 2))) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == CGRect(x: 424, y: 215, width: 600, height: 450))
        #expect(arranger.sessionsWithMovedWindows == [session])
    }

    @Test("A refused move changes no place that a person selected at an edge [control:windows-put-back-exact]")
    func putsBackAtTheEdge() async throws {
        let edge = CGRect(x: -300, y: 300, width: 600, height: 450)
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.bringHere(1))) == .done)
        port.change(1) { $0.frame = edge }
        port.change(2) { $0.minimum = CGSize(width: 900, height: 80) }
        #expect(try await arranger.arrange(request(.two(1, 2))) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == edge)
    }

    private func request(_ wanted: WindowSample.Wanted) throws -> WindowRequest {
        try WindowSample.request(wanted, on: WindowSample.phone, of: session)
    }
}
