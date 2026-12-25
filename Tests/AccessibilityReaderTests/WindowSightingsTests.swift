import CoreGraphics
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("The Windows that the Arrangement Sees")
struct WindowSightingsTests {
    @Test("Windows of the app, of a left-out process and of another level do not count [control:black-sightings]")
    func leftOutProcessDoesNotCount() {
        let own = ProcessInfo.processInfo.processIdentifier
        let entries = [
            entry(1, of: 501, level: 1501), entry(2, of: 501), entry(3, of: own), entry(4, of: 420)
        ]

        #expect(SystemWindowPort().sightings(in: entries).map(\.windowID) == [2, 4])
        #expect(SystemWindowPort { $0 == 501 }.sightings(in: entries).map(\.windowID) == [4])
    }

    private func entry(_ windowID: UInt32, of processID: Int32, level: Int = 0) -> [String: Any] {
        [
            kCGWindowNumber as String: windowID,
            kCGWindowOwnerPID as String: processID,
            kCGWindowLayer as String: level,
            kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 800, height: 600).dictionaryRepresentation
        ]
    }
}
