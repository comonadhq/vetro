import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Vetro Display")
@MainActor
struct HostVetroDisplayTests {
    @Test(
        "A stop at the Mac during a display request keeps the picture off [control:host-vetro-stop]",
        arguments: [false, true]
    )
    func stopDuringADisplayRequestHolds(isUnavailable: Bool) async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        #expect(try await ask(harness, width: 1920).rejection == nil)
        let starts = await harness.captureSource.startCallCount()

        await harness.virtualDisplays.setUnavailable(isUnavailable)
        await harness.virtualDisplays.armConfigurePause()
        let request = UUID()
        try await harness.send(Self.configure(request, width: 2400))
        await harness.virtualDisplays.waitForConfigureEntry()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.surfaceState.isCaptureSuppressedByUserStop }
        await harness.virtualDisplays.resumePausedConfigure()

        let answer = try await harness.answer(to: request)
        #expect(answer.surfaceRevision == 0)
        #expect(answer.rejection == (isUnavailable ? .virtualDisplayUnavailable : .captureFailed))
        #expect(await harness.captureSource.startCallCount() == starts)
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop)
    }

    @Test("A stop at the Mac during the start of a window keeps the window off [control:host-vetro-stop-window]")
    func stopDuringAWindowStartHolds() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let window = try await firstWindow(harness)

        await harness.captureSource.blockNextWindowStart()
        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        await harness.captureSource.awaitWindowStartEntered()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.surfaceState.isCaptureSuppressedByUserStop }
        await harness.captureSource.releaseBlockedWindowStart()

        let answer = try await harness.answer(to: request)
        #expect(answer.surfaceRevision == 0)
        #expect(answer.rejection == .captureFailed)
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop)
        #expect(!harness.controller.isCaptureActive)
    }

    @Test("A stop at the Mac during the look for a window keeps the window off [control:host-vetro-stop-look]")
    func stopDuringTheLookForAWindowHolds() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let window = try await firstWindow(harness)

        await harness.captureSource.holdNextWindowList()
        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        await harness.captureSource.awaitHeldWindowList()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.surfaceState.isCaptureSuppressedByUserStop }
        await harness.captureSource.releaseHeldWindowList()

        #expect(try await harness.answer(to: request).rejection == .captureFailed)
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop)
        #expect(await harness.captureSource.windowStartCallCount() == 0)

        let later = try await harness.requestSurface { .focusWindow(requestID: $0, identity: window) }
        #expect(later.rejection == nil)
        #expect(!harness.controller.surfaceState.isCaptureSuppressedByUserStop)
    }

    @Test("A window that closes during a display request keeps the answer [control:host-vetro-window-closes]")
    func windowThatClosesKeepsTheAnswer() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let window = try await firstWindow(harness)
        _ = try await harness.requestSurface { .focusWindow(requestID: $0, identity: window) }
        let controller = harness.controller

        let gate = UnlockAsyncTestGate()
        await gate.arm()
        let policyWork = Task { await controller.serializeOnInputPolicyQueue { await gate.pauseIfArmed() } }
        await gate.awaitEntered()
        let request = UUID()
        try await harness.send(Self.configure(request, width: 1920))
        try await waitUntilMain { !controller.surfaceState.pendingSurfaceActivationTokens.isEmpty }
        await harness.captureSource.simulateWindowInactive()
        try await waitUntilMain { controller.surfaceState.activeWindowStreamID == nil }
        await gate.release()
        await policyWork.value

        guard case let .display(shown) = try await harness.answer(to: request).surface else {
            Issue.record("The answer has no display")
            return
        }
        #expect(shown.isVirtual)
    }

    @Test("A window that closes during its start leaves a display [control:host-vetro-window-start]")
    func windowThatClosesInItsStartLeavesADisplay() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let window = try await firstWindow(harness)

        await harness.captureSource.blockNextWindowStart()
        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        await harness.captureSource.awaitWindowStartEntered()
        await harness.captureSource.simulateWindowInactive()
        try await waitUntilMain { harness.controller.surfaceState.activeWindowStreamID == nil }
        await harness.captureSource.releaseBlockedWindowStart()

        #expect(try await harness.answer(to: request).surfaceRevision == 0)
        guard case let .display(shown) = try await harness.awaitNextSurfaceOutcome().surface else {
            Issue.record("The next picture is no display")
            return
        }
        #expect(shown.displayID == 1)
    }

    @Test("A window that is gone before its start leaves a display [control:host-vetro-window-gone]")
    func windowThatIsGoneLeavesADisplay() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let window = try await firstWindow(harness)

        await harness.captureSource.blockNextWindowStart(throwing: .windowNotFound(55))
        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        await harness.captureSource.awaitWindowStartEntered()
        await harness.captureSource.releaseBlockedWindowStart()

        #expect(try await harness.answer(to: request).rejection == .windowUnavailable)
        guard case let .display(shown) = try await harness.awaitNextSurfaceOutcome().surface else {
            Issue.record("The next picture is no display")
            return
        }
        #expect(shown.displayID == 1)
    }

    @Test("A window picture that macOS refuses marks the Mac, and one that works ends it [control:host-window-screen]")
    func windowPictureTellsAboutTheScreen() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let window = try await firstWindow(harness)
        let controller = harness.controller
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { controller.surfaceState.isCaptureSuppressedByUserStop }

        await harness.captureSource.blockNextWindowStart(throwing: .screenRecordingPermissionDenied)
        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        await harness.captureSource.awaitWindowStartEntered()
        await harness.captureSource.releaseBlockedWindowStart()
        _ = try await harness.answer(to: request)
        #expect(controller.sharing.screen == .refused)

        _ = try await harness.requestSurface { .focusWindow(requestID: $0, identity: window) }
        #expect(controller.sharing.screen.proof != nil)
    }

    @Test("The end of a display that is not on the screen keeps the picture [control:host-vetro-off-unseen]")
    func endOfAnUnseenDisplayKeepsThePicture() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await ask(harness, width: 1920)
        let window = try await firstWindow(harness)
        for choice in [ControlMessageChoice.display(2), .window(window)] {
            _ = try await ask(harness, width: 1920)
            let shown = try await harness.requestSurface(choice.message)
            let off = try await harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
            #expect(off.surface == shown.surface)
            #expect(off.surfaceRevision == shown.surfaceRevision)
            #expect(off.rejection == nil)
        }
        #expect(await harness.virtualDisplays.releaseCount == 2)
    }

    @Test("A Vetro Display with new pixels gets a new picture [control:host-vetro-scale]")
    func newPixelsGetANewPicture() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        guard case let .display(first) = try await ask(harness, width: 1920).surface else {
            Issue.record("The answer has no display")
            return
        }
        for scale in [UInt8(1), 2] {
            await harness.captureSource.setDisplays([
                DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: scale),
                Self.external,
                DisplayDescriptor(
                    id: first.displayID, name: "Vetro", width: first.width, height: first.height, scaleFactor: scale
                )
            ])
            await harness.controller.handleSystemDisplaysReconfigured()
            guard case let .display(next) = try await harness.awaitNextSurfaceOutcome().surface else { return }
            #expect(next.scaleFactor == scale)
        }
        let starts = await harness.captureSource.startCallCount()
        await harness.controller.handleSystemDisplaysReconfigured()
        #expect(await harness.captureSource.startCallCount() == starts)
    }

    @Test("A new size gets a second start after one failure [control:host-vetro-second-start]")
    func newSizeGetsASecondStart() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await ask(harness, width: 1920)

        await harness.captureSource.failNextStarts(1)
        let answer = try await ask(harness, width: 2400)
        #expect(answer.rejection == nil)
        guard case let .display(shown) = answer.surface else {
            Issue.record("The answer has no display")
            return
        }
        #expect(shown.isVirtual)
        #expect(shown.width == 1200)

        await harness.captureSource.failNextStarts(2)
        #expect(try await ask(harness, width: 1920).surface == .unavailable(.captureFailed))
    }

    private enum ControlMessageChoice {
        case display(UInt32)
        case window(WindowIdentity)

        func message(_ request: UUID) -> ControlMessage {
            switch self {
            case let .display(id): .selectDisplay(requestID: request, displayID: id)
            case let .window(identity): .focusWindow(requestID: request, identity: identity)
            }
        }
    }

    private func firstWindow(_ harness: BiometricUnlockTestHarness) async throws -> WindowIdentity {
        try await harness.send(.listWindows(requestID: UUID()))
        let windows = try await harness.awaitMessage { message -> [WindowDescriptor]? in
            guard case let .windowList(_, _, windows) = message else { return nil }
            return windows
        }
        return try #require(windows.first?.identity)
    }

    private static let external = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)

    private static func configure(_ request: UUID, width: UInt32) throws -> ControlMessage {
        let viewport = try ViewportPixels(width: width, height: 1200)
        return .configureVirtualDisplay(
            requestID: request,
            request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
        )
    }

    private func ask(_ harness: BiometricUnlockTestHarness, width: UInt32) async throws -> SurfaceOutcome {
        let request = UUID()
        try await harness.send(Self.configure(request, width: width))
        return try await harness.answer(to: request)
    }

    private func start() async throws -> BiometricUnlockTestHarness {
        let window = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: nil,
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            scaleFactor: 2
        )
        return try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [
                DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2),
                Self.external
            ],
            windows: [window]
        )
    }
}
