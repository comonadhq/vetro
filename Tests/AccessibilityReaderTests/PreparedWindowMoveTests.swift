import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

struct PreparedWindowMoveTests {
    private let area = DisplayArea(
        displayID: 1,
        uuid: UUID(),
        frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
        visible: CGRect(x: 0, y: 39, width: 1800, height: 1130)
    )

    private func preview(
        width: CGFloat = 486, target: WindowAdjustment = .left, displays: [DisplayArea]? = nil
    ) async throws -> (FakeWindows, PreparedWindowMove?) {
        let focus = FakeJobWindows([.window("Notes")])
        let app = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.notes"), name: "Notes"),
            opensWebPages: false
        )
        let original = CGRect(x: 28, y: 874, width: width, height: 250)
        let windows = FakeWindows([.init(id: 1, processID: app.processID, title: "Notes", frame: original)])
        let move = await AccessibilityReader(port: focus).prepareWindowMove(
            target, for: app, in: displays ?? [area], using: windows
        )
        return (windows, move)
    }

    @Test("The two tiles use the whole chosen display and a missing display never falls back to the main one")
    func chosenDisplay() async throws {
        let other = DisplayArea(
            displayID: 3,
            uuid: UUID(),
            frame: CGRect(x: -1441, y: -400, width: 1441, height: 900),
            visible: CGRect(x: -1441, y: -368, width: 1441, height: 852)
        )
        let displays = [area, other]
        let (_, first) = try await preview(target: .tile(.left, display: 2), displays: displays)
        let (_, second) = try await preview(target: .tile(.right, display: 2), displays: displays)
        let left = try #require(first?.proposed)
        let right = try #require(second?.proposed)
        #expect(left.maxX == right.minX && left.union(right) == other.visible)
        for number in [0, -1, 3, Int.max] {
            let (port, tile) = try await preview(target: .tile(.left, display: number), displays: displays)
            #expect(tile == nil && port.effects.isEmpty)
        }
    }

    @Test("A window at the bottom can fill a whole tile and return without clipping", arguments: [486, 1050])
    func tiledAtBottom(width: Int) async throws {
        let (windows, proposal) = try await preview(width: CGFloat(width))
        let move = try #require(proposal)
        let visible = area.visible
        windows.onWrite { [weak windows] _ in
            windows?.change(1) { window in
                window.frame = window.frame.intersection(visible)
            }
        }
        #expect(move.apply(restoring: false, while: { true }) == .done)
        try #require(windows.frame(1) == move.proposed)
        #expect(move.apply(restoring: true, while: { true }) == .done)
        #expect(windows.frame(1) == move.original)
    }

    @Test("An interrupted tile never resizes a window after permission or the reviewed frame changes")
    func interrupted() async throws {
        let (windows, first) = try await preview()
        let move = try #require(first)
        #expect(move.apply(restoring: false, while: { windows.effects.isEmpty }) == .unconfirmed)
        #expect(windows.effects == [.position(1, move.proposed.origin)])

        let (other, second) = try await preview()
        let review = try #require(second)
        other.onWrite { [weak other] _ in other?.change(1) { $0.frame.origin.x += 10 } }
        #expect(review.apply(restoring: false, while: { true }) == .unconfirmed)
        #expect(other.effects == [.position(1, review.proposed.origin)])
    }
}
