import AppKit
import CapturePipeline
import CoreProtocol
import ImageIO
import Testing
@testable import VetroHost

@MainActor
@Suite("Mac app icons", .timeLimit(.minutes(1)))
struct WindowIconTests {
    @Test("The Mac sends only its system icon to a compatible client [control:host-hardware-icon]")
    func computer() async throws {
        for enabled in [true, false] {
            let harness = try await BiometricUnlockTestHarness.start(
                initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
            )
            defer { Task { await harness.stop() } }
            let features = enabled ? ProtocolFeatureSet.v1Baseline : .v1Baseline.subtracting(.macHardwareIcon)
            try await harness.send(.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)))
            _ = try await harness.awaitNextSurfaceOutcome()
            if enabled {
                harness.controller.answers.macIconSession = UUID()
                try await harness.send(.device(.requestMacHardwareIcon))
                try await harness.send(.device(.requestMacHardwareIcon))
            }
            try await harness.send(.ping(timestampMs: 42))
            var icons: [MacHardwareIcon] = []
            let _: Bool = try await harness.awaitMessage {
                if case let .device(.macHardwareIcon(icon)) = $0 { icons.append(icon) }
                if case .pong(timestampMs: 42) = $0 { return true }
                return nil
            }
            #expect(icons.count == (enabled ? 1 : 0))
            if enabled {
                let icon = try #require(icons.first)
                #expect(icon.png.count <= MacHardwareIcon.maxBytes)
                let source = try #require(CGImageSourceCreateWithData(icon.png as CFData, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                #expect(image.width == MacHardwareIcon.side && image.height == MacHardwareIcon.side)
                #expect(CGImageSourceGetCount(source) == 1)
            }
        }
    }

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
