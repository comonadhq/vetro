import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Display Set")
@MainActor
struct HostDisplaySetTests {
    @Test(
        "A display change during an open request waits, and the phone gets its answer [control:host-display-set-waits]"
    )
    func displayChangeWaitsForTheAnswer() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.holdNextStart()
        let request = UUID()
        let choice = try ControlMessage.selectDisplay(requestID: request, displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: choice))
        await harness.captureSource.awaitHeldStart()
        await harness.captureSource.setDisplays([Self.external])
        let change = Task { await harness.controller.handleSystemDisplaysReconfigured() }
        await change.value
        await harness.captureSource.releaseHeldStart()

        let answer = try await harness.awaitNextSurfaceOutcome()
        #expect(answer.requestID == request)
        #expect(try answer.surface == (Self.surface(of: Self.external)))
    }

    @Test("A display with a new size gets a new picture and a new click area [control:host-display-set-area]")
    func newSizeGetsANewClickArea() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let first = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.setDisplays([Self.resized, Self.external])
        await harness.controller.handleSystemDisplaysReconfigured()

        let next = try await harness.awaitNextSurfaceOutcome()
        #expect(next.surfaceRevision == first.surfaceRevision + 1)
        #expect(try next.surface == (Self.surface(of: Self.resized)))
        await harness.controller.handleSystemDisplaysReconfigured()
        #expect(harness.controller.activeSurfaceOutcome?.surfaceRevision == next.surfaceRevision)
    }

    @Test("A request that starts during a display check keeps its answer [control:host-display-set-late]")
    func requestDuringACheckKeepsItsAnswer() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.setDisplays([Self.external])
        await harness.captureSource.holdNextList()
        let change = Task { await harness.controller.handleSystemDisplaysReconfigured() }
        await harness.captureSource.awaitHeldList()
        await harness.captureSource.holdNextStart()
        let request = UUID()
        let choice = try ControlMessage.selectDisplay(requestID: request, displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: choice))
        await harness.captureSource.awaitHeldStart()
        await harness.captureSource.releaseHeldList()
        await change.value
        await harness.captureSource.releaseHeldStart()

        let answer = try await harness.awaitNextSurfaceOutcome()
        #expect(answer.requestID == request)
        #expect(try answer.surface == (Self.surface(of: Self.external)))
    }

    @Test("A stop at the Mac during a new start keeps the picture off [control:host-display-set-stop]")
    func stopDuringANewStartKeepsThePictureOff() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let first = try await harness.awaitNextSurfaceOutcome()
        let controller = harness.controller
        let session = try #require(controller.activeSessionID)
        let oldPicture = try #require(controller.surfaceState.activeDisplayStreamID)

        await harness.captureSource.setDisplays([Self.resized, Self.external])
        await harness.captureSource.holdNextStart()
        let change = Task { await controller.handleSystemDisplaysReconfigured() }
        await harness.captureSource.awaitHeldStart()
        await controller.handleDisplayInactiveEvent(ownerID: session, streamID: oldPicture, reason: .userStopped)
        await harness.captureSource.releaseHeldStart()
        await change.value

        #expect(!controller.isCaptureActive)
        #expect(controller.surfaceState.isCaptureSuppressedByUserStop)
        #expect(controller.activeSurfaceOutcome == first)
        let starts = await harness.captureSource.startCallCount()
        try await controller.restartActiveSurface(sessionID: session, on: #require(controller.sessionArbiter))
        #expect(await harness.captureSource.startCallCount() == starts)
    }

    private static let builtIn = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
    private static let resized = DisplayDescriptor(id: 1, name: "Built-in", width: 1440, height: 900, scaleFactor: 2)
    private static let external = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)

    private static func surface(of display: DisplayDescriptor) throws -> SurfaceDescriptor {
        try .display(DisplaySurfaceInfo(
            displayID: display.id,
            isVirtual: false,
            aspect: nil,
            width: UInt16(display.width),
            height: UInt16(display.height),
            scaleFactor: UInt8(display.scaleFactor)
        ))
    }

    private func start() async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.builtIn, Self.external]
        )
    }
}
