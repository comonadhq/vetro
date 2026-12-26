import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("Window Return")
struct WindowReturnTests {
    private let session = UUID()

    @Test("A slow app keeps its record, and its window goes back in a later try [control:windows-return-slow]")
    func slowWindowGoesBackLater() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        for id in [UInt32(1), 2] {
            #expect(try await arranger.arrange(request(.one(id), on: WindowSample.phone)) == .done)
        }
        port.change(1) { $0.isSilent = true }
        arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(2) == WindowSample.frame(2))
        #expect(arranger.claimedWindows(of: session) == [1])

        port.displays = [WindowSample.main]
        port.change(1) {
            $0.isSilent = false
            $0.frame = CGRect(x: 0, y: 39, width: 640, height: 1078)
        }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("Windows that macOS moves for a new display shape still go back [control:windows-return-shape]")
    func newShapeKeepsEachRecord() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.phone)) == .done)
        #expect(try await arranger.arrange(request(.one(2), on: WindowSample.phone)) == .done)
        #expect(arranger.keepForNewShape(of: session, on: 9) == .one(WindowSample.id(2)))
        #expect(arranger.hasWindowsThatFollow(session))
        for id in [UInt32(1), 2] {
            port.change(id) { $0.frame = CGRect(x: 1728, y: 25, width: 640, height: 615) }
        }
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        port.displays = [WindowSample.main, WindowSample.wide]
        #expect(try await arranger.arrange(request(.one(2), on: WindowSample.wide)) == .done)
        await arranger.followDisplay(session) { true }

        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
        #expect(port.frame(2) == WindowSample.frame(2))
    }

    @Test("A refused move on another display keeps the record of the first one [control:windows-return-refused]")
    func refusedMoveKeepsTheRecord() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.phone)) == .done)
        port.change(2) { $0.minimum = CGSize(width: 1800, height: 80) }
        let two = try request(.two(1, 2), on: WindowSample.main)
        #expect(await arranger.arrange(two) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == WindowSample.phone.visible)

        arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
    }

    @Test("A new shape during the wait writes no old frame and keeps the layout [control:windows-shape-race]")
    func newShapeDuringTheWait() async throws {
        let (port, arranger) = WindowSample.start([1])
        let session = session
        let moved = CGRect(x: 1728, y: 25, width: 640, height: 615)
        port.onPause {
            #expect(arranger.keepForNewShape(of: session, on: 9) == .one(WindowSample.id(1)))
            port.change(1) { $0.frame = moved }
        }
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.phone)) == .done)
        #expect(port.frame(1) == moved)
    }

    @Test("A size that an app applies after its time limit does not lose the window")
    func lateSizeIsKnown() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.change(1) { $0.isSilent = true }
        let refused = try await arranger.arrange(request(.one(1), on: WindowSample.phone))
        #expect(refused == .refused(.notResponding, windowID: 1))
        port.change(1) {
            $0.isSilent = false
            $0.frame = CGRect(origin: WindowSample.frame(1).origin, size: WindowSample.phone.visible.size)
        }
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
    }

    @Test("A window that a person moved stays, also when its display is gone [control:windows-return-person]")
    func personKeepsTheWindow() async throws {
        let (port, arranger) = WindowSample.start([1])
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.phone)) == .done)
        let chosen = CGRect(x: 77, y: 300, width: 640, height: 800)
        port.change(1) { $0.frame = chosen }
        arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
        port.displays = [WindowSample.main]
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == chosen)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A window that a person moved after a slow try stays there [control:windows-return-later]")
    func personMovesTheSlowWindow() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.one(2), on: WindowSample.main)) == .done)
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.phone)) == .done)
        port.change(1) { $0.isSilent = true }
        port.change(2) { $0.isSilent = true }
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        port.displays = [WindowSample.main]
        port.change(1) { $0.frame = CGRect(x: 0, y: 39, width: 640, height: 1078) }
        await arranger.returnClaimedWindows(of: session)
        #expect(arranger.claimedWindows(of: session).sorted() == [1, 2])

        let chosen = CGRect(x: 77, y: 300, width: 640, height: 800)
        for id in [UInt32(1), 2] {
            port.change(id) {
                $0.isSilent = false
                $0.frame = chosen
            }
        }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == chosen)
        #expect(port.frame(2) == chosen)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A display that comes back late gets its window in a later try [control:windows-return-late-display]")
    func lateDisplayGetsItsWindow() async throws {
        let (port, arranger) = try await startOnTheDesk()
        let moved = CGRect(x: 0, y: 39, width: 640, height: 1078)
        port.change(1) { $0.frame = moved }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == moved)
        #expect(arranger.claimedWindows(of: session) == [1])

        port.displays = [WindowSample.main, WindowSample.desk]
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == Self.onTheDesk)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A window that macOS puts back on a late display still goes back [control:windows-return-restored]")
    func restoredWindowGoesBack() async throws {
        let (port, arranger) = WindowSample.start([1])
        port.displays = [WindowSample.main, WindowSample.desk]
        port.change(1) { $0.frame = Self.onTheDesk }
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.desk)) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: nil), areas: port.displays)
        port.displays = [WindowSample.main]
        port.change(1) { $0.frame = CGRect(x: 0, y: 39, width: 1728, height: 1055) }
        await arranger.returnClaimedWindows(of: session)
        #expect(arranger.claimedWindows(of: session) == [1])

        port.displays = [WindowSample.main, WindowSample.desk]
        port.change(1) { $0.frame = WindowSample.desk.visible }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == Self.onTheDesk)
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("When a display never comes back, its window ends inside another one [control:windows-return-lost-display]")
    func lostDisplayKeepsItsWindowInside() async throws {
        let (port, arranger) = try await startOnTheDesk()
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == CGRect(x: 1740, y: 216, width: 600, height: 450))
        await arranger.endReturn([1], of: session)
        #expect(port.frame(1) == CGRect(x: 1128, y: 216, width: 600, height: 450))
        #expect(arranger.sessionsWithMovedWindows.isEmpty)
    }

    @Test("A window that changed on the phone display still goes back [control:windows-return-inside]", arguments: [
        WindowReturnCause.displayOff(9), .sessionEnd(vetroDisplayID: 9)
    ])
    func changedOnTheLostDisplay(end: WindowReturnCause) async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        #expect(try await arranger.arrange(request(.one(2), on: WindowSample.main)) == .done)
        port.change(1) { $0.frame = CGRect(x: 1750, y: 300, width: 500, height: 700) }
        port.change(2) { $0.frame = CGRect(x: 1700, y: 200, width: 600, height: 400) }
        arranger.claimWindows(of: session, after: end, areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
        #expect(port.frame(2) == WindowSample.frame(2))
    }

    @Test("A tap that moves a window off the lost display ends its early return [control:windows-return-tap]")
    func tapDuringTheReturnWins() async throws {
        let (port, arranger) = WindowSample.start([1])
        let session = session
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        port.onWrite { _ in arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays) }
        port.onPause { await arranger.returnClaimedWindows(of: session) }
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.main)) == .done)
        #expect(port.frame(1) == WindowSample.main.visible)
        #expect(arranger.sessionsWithMovedWindows == [session])

        port.onWrite { _ in }
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: nil), areas: port.displays)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
    }

    @Test("A tap in the next Session takes over a window that still goes back [control:windows-return-next-session]")
    func nextSessionTakesTheWindow() async throws {
        let (port, arranger) = WindowSample.start([1])
        let session = session
        let next = UUID()
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        port.displays = [WindowSample.main]
        port.change(1) { $0.frame = CGRect(x: 0, y: 39, width: 600, height: 450) }

        #expect(try await arranger.arrange(WindowSample.request(.one(1), on: WindowSample.main, of: next)) == .done)
        #expect(arranger.sessionsWithMovedWindows == [next])
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.main.visible)

        arranger.claimWindows(of: next, after: .sessionEnd(vetroDisplayID: nil), areas: port.displays)
        await arranger.returnClaimedWindows(of: next)
        #expect(port.frame(1) == WindowSample.frame(1))
    }

    @Test("A refused tap keeps the return from a lost display [control:windows-return-refused-tap]")
    func refusedTapDuringTheReturn() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        let session = session
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        port.change(2) { $0.minimum = CGSize(width: 1800, height: 80) }
        port.onWrite { count in
            if count == 3 {
                arranger.claimWindows(of: session, after: .displayOff(9), areas: port.displays)
            }
        }
        let two = try request(.two(1, 2), on: WindowSample.main)
        #expect(await arranger.arrange(two) == .refused(.tooLarge, windowID: 2))
        #expect(arranger.claimedWindows(of: session) == [1])

        port.displays = [WindowSample.main]
        port.change(1) { $0.frame = CGRect(x: 0, y: 39, width: 600, height: 450) }
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == WindowSample.frame(1))
    }

    @Test("A refused tap in the next Session keeps the first place [control:windows-return-refused-next]")
    func refusedTapOfTheNextSession() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        let session = session
        let next = UUID()
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        port.displays = [WindowSample.main]
        let placeOfMacOS = CGRect(x: 0, y: 39, width: 600, height: 450)
        port.change(1) { $0.frame = placeOfMacOS }
        port.change(2) { $0.minimum = CGSize(width: 1800, height: 80) }

        let two = try WindowSample.request(.two(1, 2), on: WindowSample.main, of: next)
        #expect(await arranger.arrange(two) == .refused(.tooLarge, windowID: 2))
        #expect(port.frame(1) == placeOfMacOS)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == placeOfMacOS)

        arranger.claimWindows(of: next, after: .sessionEnd(vetroDisplayID: nil), areas: port.displays)
        await arranger.returnClaimedWindows(of: next)
        #expect(port.frame(1) == WindowSample.frame(1))
        #expect(!arranger.claimedWindows(of: next).contains(1))
    }

    @Test("Only a window in front on the same display ends a layout, and a sheet does not [control:windows-layout]")
    func layoutLooksAtItsDisplay() async throws {
        let (port, arranger) = WindowSample.start([1, 2, 3])
        #expect(try await arranger.arrange(request(.two(1, 2), on: WindowSample.phone)) == .done)
        let onPhone = CGRect(x: 1800, y: 100, width: 300, height: 200)
        port.add(WindowSample.window(8, process: 101, frame: onPhone))
        port.add(WindowSample.window(9, process: 109, frame: onPhone.offsetBy(dx: -1790, dy: 0)))
        #expect(arranger.layout(of: session, on: 9) == .two(1, 2))
        #expect(arranger.keepForNewShape(of: session, on: 9) == .two(WindowSample.id(1), WindowSample.id(2)))
        port.change(3) { $0.frame = onPhone }
        #expect(arranger.layout(of: session, on: 9) == .two(1, 2))
        port.bringToFront(3)
        #expect(arranger.layout(of: session, on: 9) == .none)
    }

    @Test("A window from Bring Here gets no layout again after a new shape")
    func bringHereIsNoLayout() async throws {
        let (_, arranger) = WindowSample.start([1])
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        #expect(arranger.keepForNewShape(of: session, on: 9) == nil)
        #expect(arranger.hasWindowsThatFollow(session))
    }

    @Test("A window that cannot fill its place goes to the center of it [control:windows-center]")
    func limitedWindowIsCentered() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        port.change(1) { $0.maximum = CGSize(width: 715, height: 10000) }
        #expect(try await arranger.arrange(request(.one(1), on: WindowSample.main)) == .done)
        #expect(port.frame(1) == CGRect(x: 506, y: 25, width: 715, height: 1092))
        #expect(try await arranger.arrange(request(.two(1, 2), on: WindowSample.main)) == .done)
        #expect(port.frame(1) == CGRect(x: 74, y: 25, width: 715, height: 1092))
    }

    @Test("A second window with a fixed size gets the center of the rest, or both go back")
    func fixedWindowGetsTheRest() async throws {
        let (port, arranger) = WindowSample.start([1, 2])
        port.change(1) { $0.minimum = CGSize(width: 1100, height: 80) }
        port.change(2) { $0.canResize = false }
        #expect(try await arranger.arrange(request(.two(1, 2), on: WindowSample.main)) == .done)
        #expect(port.frame(2) == CGRect(x: 1114, y: 346, width: 600, height: 450))
        port.change(1) { $0.minimum = CGSize(width: 1200, height: 80) }
        let two = try request(.two(1, 2), on: WindowSample.main)
        #expect(await arranger.arrange(two) == .refused(.tooLarge, windowID: 2))
    }

    private static let onTheDesk = CGRect(x: -1500, y: 200, width: 600, height: 450)

    private func startOnTheDesk() async throws -> (FakeWindows, WindowArranger) {
        let (port, arranger) = WindowSample.start([1])
        port.displays = [WindowSample.main, WindowSample.desk, WindowSample.phone]
        port.change(1) { $0.frame = Self.onTheDesk }
        #expect(try await arranger.arrange(request(.bringHere(1), on: WindowSample.phone)) == .done)
        arranger.claimWindows(of: session, after: .sessionEnd(vetroDisplayID: 9), areas: port.displays)
        port.displays = [WindowSample.main]
        return (port, arranger)
    }

    private func request(_ wanted: WindowSample.Wanted, on area: DisplayArea) throws -> WindowRequest {
        try WindowSample.request(wanted, on: area, of: session)
    }
}
