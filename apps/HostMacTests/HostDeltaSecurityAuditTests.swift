import AskEngine
import AVFAudio
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Host Delta Security Audit Regression Tests", .serialized, .timeLimit(.minutes(1)))
struct HostDeltaSecurityAuditTests {
    private let suite = DesktopAskTests()

    @Test("Immediate click target fails closed on foreign PID and missing AXWindow ancestor")
    func immediateClickTargetRejectsForeignPIDAndMissingWindow() throws {
        let front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let reader = AccessibilityReader(port: suite.windows)

        suite.windows.show([FakePart(
            role: "AXGroup",
            title: "Overlay",
            parts: [.button("Allow").placed(x: 100, y: 100)]
        )])
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.show([.window("Prompt", [.button("Allow").placed(x: 100, y: 100)])])
        let buttonEl = try #require(suite.windows.state.withLock {
            $0.parts.first { $0.value.title == "Allow" }?.key
        })
        suite.windows.state.withLock { $0.elementPIDs[buttonEl] = FakeJobWindows.processID + 100 }
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.state.withLock { $0.elementPIDs.removeAll() }
        let valid = reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front)
        #expect(valid?.name == "Allow" && valid?.kind == .button)
    }
}
