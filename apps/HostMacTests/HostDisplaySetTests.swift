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
        await harness.captureSource.setDisplays([external])
        let change = Task { await harness.controller.handleSystemDisplaysReconfigured() }
        await change.value
        await harness.captureSource.releaseHeldStart()

        let answer = try await harness.awaitNextSurfaceOutcome()
        #expect(answer.requestID == request)
        #expect(try answer.surface == (Self.surface(of: external)))
    }

    @Test("A display with a new size gets a new picture and a new click area [control:host-display-set-area]")
    func newSizeGetsANewClickArea() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let first = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.setDisplays([resized, external])
        await harness.controller.handleSystemDisplaysReconfigured()

        let next = try await harness.awaitNextSurfaceOutcome()
        #expect(next.surfaceRevision == first.surfaceRevision + 1)
        #expect(try next.surface == (Self.surface(of: resized)))
        await harness.controller.handleSystemDisplaysReconfigured()
        #expect(harness.controller.activeSurfaceOutcome?.surfaceRevision == next.surfaceRevision)

        let moved = DisplayBounds(originX: 1920, originY: 0, width: 1440, height: 900)
        harness.captureSource.displayBounds.set(moved)
        await harness.controller.handleSystemDisplaysReconfigured()
        let last = try await harness.awaitNextSurfaceOutcome()
        #expect(last.surfaceRevision == next.surfaceRevision + 1)
        let input = await harness.controller.inputEngine.currentSurfaceState
        guard case let .ready(.display(_, _, clickArea)) = input else {
            Issue.record("The Mac takes no clicks")
            return
        }
        #expect(clickArea == moved)
    }

    @Test("A request that starts during a display check keeps its answer [control:host-display-set-late]")
    func requestDuringACheckKeepsItsAnswer() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.setDisplays([external])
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
        #expect(try answer.surface == (Self.surface(of: external)))
    }

    @Test(
        "A stop at the Mac during an automatic start keeps the picture off [control:host-display-set-stop]",
        arguments: [[resized, external], [external]]
    )
    func stopDuringAnAutomaticStartHolds(displays: [DisplayDescriptor]) async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let controller = harness.controller
        let session = try #require(controller.activeSessionID)

        await harness.captureSource.setDisplays(displays)
        await harness.captureSource.holdNextStart()
        let change = Task { await controller.handleSystemDisplaysReconfigured() }
        await harness.captureSource.awaitHeldStart()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { controller.surfaceState.isCaptureSuppressedByUserStop }
        await harness.captureSource.releaseHeldStart()
        await change.value

        #expect(!controller.isCaptureActive)
        #expect(controller.surfaceState.activeDisplayStreamID == nil)
        let starts = await harness.captureSource.startCallCount()
        try await controller.restartActiveSurface(sessionID: session, on: #require(controller.sessionArbiter))
        #expect(await harness.captureSource.startCallCount() == starts)
        #expect(controller.surfaceState.isCaptureSuppressedByUserStop)
    }

    @Test("A display change before the welcome waits for the welcome [control:host-display-set-welcome]")
    func changeBeforeTheWelcomeWaits() async throws {
        let harness = try await start(sendHello: false)
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.activeSessionID != nil }
        await harness.controller.handleSystemDisplaysReconfigured()
        await harness.captureSource.holdNextStart()
        try await harness.sendHello()
        await harness.captureSource.awaitHeldStart()
        await harness.captureSource.setDisplays([resized])
        await harness.controller.handleSystemDisplaysReconfigured()
        await harness.captureSource.releaseHeldStart()

        guard case let .welcome(welcome) = try await harness.nextControlMessage() else {
            Issue.record("The welcome is not the first message")
            return
        }
        #expect(welcome.displays == [resized])
        #expect(try await harness.awaitNextSurfaceOutcome().surface == Self.surface(of: builtIn))
        #expect(try await harness.awaitNextSurfaceOutcome().surface == Self.surface(of: resized))
        #expect(try await harness.awaitMessage(Self.displayList) == [resized])
    }

    @Test("The last display list of the phone is the present one [control:host-display-set-list]")
    func lastListIsThePresentOne() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.captureSource.setDisplays([resized, external])
        await harness.captureSource.holdNextStart()
        let change = Task { await harness.controller.handleSystemDisplaysReconfigured() }
        await harness.captureSource.awaitHeldStart()
        await harness.captureSource.setDisplays([resized])
        await harness.controller.handleSystemDisplaysReconfigured()
        await harness.captureSource.releaseHeldStart()
        await change.value

        try await harness.send(.ping(timestampMs: 7))
        var lists: [[DisplayDescriptor]] = []
        while true {
            let message = try await harness.nextControlMessage()
            if message == .pong(timestampMs: 7) { break }
            Self.displayList(in: message).map { lists.append($0) }
        }
        #expect(lists.last == [resized])
    }

    @Test("The first display of a Mac during a Session gives a picture with no tap [control:host-display-set-first]")
    func firstDisplayGivesAPicture() async throws {
        let harness = try await start(displays: [])
        defer { Task { await harness.stop() } }
        let controller = harness.controller
        #expect(try await harness.awaitNextSurfaceOutcome().surface == .unavailable(.noDisplays))
        try await waitUntilMain {
            controller.activeSessionWelcomeSent && controller.surfaceState.pendingSurfaceActivationTokens.isEmpty
        }

        await harness.captureSource.setDisplays([external])
        await controller.handleSystemDisplaysReconfigured()
        try #require(controller.isCaptureActive)
        #expect(try await harness.awaitNextSurfaceOutcome().surface == Self.surface(of: external))
        #expect(try await harness.awaitMessage(Self.displayList) == [external])
    }

    private static func displayList(in message: ControlMessage) -> [DisplayDescriptor]? {
        guard case let .displaysUpdated(displays) = message else { return nil }
        return displays
    }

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

    private func start(
        displays: [DisplayDescriptor] = [builtIn, external],
        sendHello: Bool = true
    ) async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: displays,
            sendHello: sendHello
        )
    }
}

private let builtIn = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
private let resized = DisplayDescriptor(id: 1, name: "Built-in", width: 1440, height: 900, scaleFactor: 2)
private let external = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)
