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

        arranger.claimWindows(of: session)
        await arranger.returnClaimedWindows(of: session)
        #expect(port.frame(1) == Self.low)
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

    private func request(_ wanted: WindowSample.Wanted) throws -> WindowRequest {
        try WindowSample.request(wanted, on: WindowSample.phone, of: session)
    }
}
