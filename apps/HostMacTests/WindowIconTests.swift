import AppKit
import CapturePipeline
import CoreProtocol
import ImageIO
import Testing
@testable import VetroHost

@MainActor
@Suite("Mac app icons", .timeLimit(.minutes(1)))
struct WindowIconTests {
    @Test("A listed app sends a small static icon with no window contents [control:host-window-icon]")
    func sendsIcon() async throws {
        let app = NSRunningApplication.current
        let bundle = try #require(app.bundleIdentifier)
        let identity = try WindowIdentity(windowID: 52, ownerPID: app.processIdentifier, catalogRevision: 1)
        func descriptor(_ bundleID: String) throws -> WindowDescriptor {
            try WindowDescriptor(
                identity: identity, title: "Private", applicationName: "App", bundleID: bundleID, availability: .visible
            )
        }
        let wrong = try descriptor("com.example.wrong")
        #expect(WindowAppIcon.source(for: wrong) == nil)
        let entry = try AdvertisedWindowEntry(
            descriptor: descriptor(bundle),
            windowFrameGlobalPoints: SurfaceRect(x: 10, y: 10, width: 240, height: 160),
            scaleFactor: 2
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, windows: [entry]
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let listID = UUID()
        try await harness.send(.listWindows(requestID: listID))
        let windows: [WindowDescriptor] = try await harness.awaitMessage { message in
            if case .windowList(listID, _, let list) = message { list } else { nil }
        }
        let window = try #require(windows.first).identity
        let id = UUID()
        try await harness.send(.windows(.icons(requestID: id, WindowIconRequest([window]))))
        let icon: WindowIcon = try await harness.awaitMessage { message in
            if case .windows(.icon(id, let answer)) = message { answer } else { nil }
        }
        #expect(icon.window == window)
        let source = try #require(CGImageSourceCreateWithData(icon.png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 96 && image.height == 96)
        #expect(icon.png.count <= WindowIcon.maxBytes)
        let gate = harness.controller.makeWindowListSendAuthorization()
        #expect(gate.isAuthorized())
        harness.powerPort.setScreenLocked(true)
        #expect(!gate.performAuthorizedSubmit { Issue.record("Sent a late icon") })
        harness.powerPort.setScreenLocked(false)
        harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
        #expect(!gate.isAuthorized())
    }
}
