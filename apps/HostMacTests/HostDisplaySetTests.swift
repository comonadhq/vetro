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

    private static let builtIn = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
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
