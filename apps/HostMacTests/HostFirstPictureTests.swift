import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("First picture of a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostFirstPictureTests {
    private static let builtIn = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    private static let second = DisplayDescriptor(id: 2, name: "Desk", width: 640, height: 360, scaleFactor: 2)

    @Test("A slow first picture does not hold the welcome, and it comes later [control:host-first-picture-limit]")
    func slowPictureDoesNotHoldTheWelcome() async throws {
        let harness = try await start([Self.builtIn])
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextStart()

        let start = ContinuousClock.now
        let welcome = try await sayHello(on: harness)
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(welcome.displays.isEmpty)
        #expect(try await !takesInput(harness))

        await harness.captureSource.releaseHeldStart()
        #expect(try await harness.awaitMessage(displayList) == [1])
        #expect(try await shownDisplay(harness.awaitNextSurfaceOutcome())?.displayID == 1)
        #expect(try await takesInput(harness))
        #expect(harness.controller.sharing.screen.proof != nil)
    }

    @Test("The limit of the first picture is below the patience of the phone [control:host-first-picture-time]")
    func limitIsTwoSeconds() {
        #expect(makeRemoteSetupHost(hostTailnet: nil).firstPictureTime == .seconds(2))
    }

    @Test(
        "A request in the wait also serves a phone that dropped its number [control:host-first-picture-owed]"
    )
    func requestInTheWaitGivesAPictureToALatePhone() async throws {
        let harness = try await start([Self.builtIn])
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextStart()
        _ = try await sayHello(on: harness)

        let request = UUID()
        try await harness.send(.selectDisplay(requestID: request, displayID: 1))
        let first = try await harness.awaitNextSurfaceOutcome()
        let answer = try await harness.awaitNextSurfaceOutcome()

        #expect(first.requestID == nil)
        #expect(shownDisplay(first)?.displayID == 1)
        #expect(answer.requestID == request)
        #expect(answer.surfaceRevision == first.surfaceRevision)
        #expect(try await takesInput(harness))

        await harness.captureSource.releaseHeldStart()
        try await waitUntilMain { harness.controller.surfaceState.pendingSurfaceActivationTokens.isEmpty }
        let next = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(next.surfaceRevision > answer.surfaceRevision)
    }

    @Test("A choice of the phone wins over a first picture that still waits [control:host-first-picture-choice]")
    func choiceWinsOverTheFirstPicture() async throws {
        let harness = try await start([Self.builtIn, Self.second])
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextList()
        _ = try await sayHello(on: harness)

        let answer = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }
        #expect(shownDisplay(answer)?.displayID == 2)
        await harness.captureSource.releaseHeldList()
        _ = try await harness.awaitMessage(displayList)

        #expect(shownDisplay(harness.controller.activeSurfaceOutcome)?.displayID == 2)
        #expect(await harness.captureSource.startCallCount() == 1)
    }

    @Test("A display that changes in the wait gives its new size and list [control:host-first-picture-displays]")
    func changeInTheWaitIsNotLost() async throws {
        let harness = try await start([Self.builtIn])
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextStart()
        _ = try await sayHello(on: harness)

        let larger = DisplayDescriptor(id: 1, name: "Built-in", width: 800, height: 600, scaleFactor: 2)
        await harness.captureSource.setDisplays([larger, Self.second])
        await harness.controller.handleSystemDisplaysReconfigured()
        await harness.captureSource.releaseHeldStart()

        var width: UInt16?
        var displays: [UInt32] = []
        for _ in 0 ..< 16 where width != 800 || displays != [1, 2] {
            switch try await harness.nextControlMessage() {
            case let .surfaceChanged(outcome): width = shownDisplay(outcome).map { UInt16($0.width) }
            case let .displaysUpdated(shown): displays = shown.map(\.id)
            default: continue
            }
        }
        try await harness.send(.ping(timestampMs: 7))
        while true {
            let message = try await harness.nextControlMessage()
            if message == .pong(timestampMs: 7) {
                break
            }
            displays = displayList(in: message) ?? displays
        }
        #expect(width == 800)
        #expect(displays == [1, 2])
    }

    @Test(
        "A window that is gone keeps the first picture, and one that is there wins [control:host-first-picture-window]",
        arguments: [true, false]
    )
    func windowChoiceInTheWait(isGone: Bool) async throws {
        let entry = try AdvertisedWindowEntry(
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
        let harness = try await start([Self.builtIn], windows: [entry])
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextStart()
        _ = try await sayHello(on: harness)
        try await harness.send(.listWindows(requestID: UUID()))
        let window = try await harness.awaitMessage { message -> WindowIdentity? in
            if case let .windowList(_, _, windows) = message { windows.first?.identity } else { nil }
        }
        if isGone {
            await harness.captureSource.setWindows([])
        }

        let request = UUID()
        try await harness.send(.focusWindow(requestID: request, identity: window))
        let answer = try await harness.answer(to: request)
        #expect(answer.rejection == (isGone ? .windowUnavailable : nil))
        await harness.captureSource.releaseHeldStart()

        if isGone {
            let first = try await harness.awaitNextSurfaceOutcome()
            #expect(first.requestID == nil)
            #expect(shownDisplay(first)?.displayID == 1)
        } else {
            _ = try await harness.awaitMessage(displayList)
            guard case .window = harness.controller.activeSurfaceOutcome?.surface else {
                Issue.record("The first picture took the place of the window")
                return
            }
        }
        #expect(try await takesInput(harness))
    }

    @Test(
        "The question of a Session that ended leaves no open question behind [control:host-first-picture-question]",
        arguments: [
            (nil, HostScreenAccess.switchOn),
            (CaptureError.screenRecordingPermissionDenied, .refused)
        ]
    )
    func endedSessionEndsTheQuestion(error: CaptureError?, access: HostScreenAccess) async throws {
        let harness = try await start([Self.builtIn])
        defer { Task { await harness.stop() } }
        let controller = harness.controller
        let prompts = MutablePromptBox(nil)
        controller.macPromptFinder = prompts
        controller.sharing.screenServices.questionTime = .milliseconds(10)
        await harness.captureSource.holdNextStart(throwing: error)
        _ = try await sayHello(on: harness)
        prompts.set(OpenMacPrompt(prompt: .question, window: 9, supportsRemoteDialogAction: false))
        try await waitUntilMain { controller.sharing.screen.isAsking }

        await harness.client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(controller.sharing.screen.isAsking)
        prompts.set(nil)
        await harness.captureSource.releaseHeldStart()

        try await waitUntilMain { !controller.sharing.screen.isAsking }
        #expect(controller.sharing.screen == access)
    }

    private func displayList(in message: ControlMessage) -> [UInt32]? {
        guard case let .displaysUpdated(displays) = message else {
            return nil
        }
        return displays.map(\.id)
    }

    private func start(
        _ displays: [DisplayDescriptor],
        windows: [AdvertisedWindowEntry] = []
    ) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: displays,
            windows: windows,
            sendHello: false
        )
        harness.controller.firstPictureTime = .milliseconds(20)
        return harness
    }

    private func sayHello(on harness: BiometricUnlockTestHarness) async throws -> WelcomePayload {
        try await harness.sendHello()
        return try await harness.awaitMessage { message in
            if case let .welcome(welcome) = message { welcome } else { nil }
        }
    }

    private func takesInput(_ harness: BiometricUnlockTestHarness) async throws -> Bool {
        let sessionID = try #require(harness.controller.activeSessionID)
        guard case let .active(_, inputEnabled, _) = await harness.controller.server?.sessionPhase(for: sessionID)
        else {
            return false
        }
        return inputEnabled
    }

    private func shownDisplay(_ outcome: SurfaceOutcome?) -> DisplaySurfaceInfo? {
        guard case let .display(info) = outcome?.surface else {
            return nil
        }
        return info
    }
}

extension HostFirstPictureTests {
    @Test("Ask Again gives an open Session its picture [control:host-first-picture-again]")
    func laterCheckGivesTheSessionItsPicture() async throws {
        let harness = try await start([Self.builtIn])
        defer { Task { await harness.stop() } }
        let controller = harness.controller
        await harness.captureSource.holdNextStart(throwing: .screenRecordingPermissionDenied)
        _ = try await sayHello(on: harness)
        await harness.captureSource.releaseHeldStart()
        #expect(try await harness.awaitNextSurfaceOutcome().surface == .unavailable(.screenRecordingDenied))
        #expect(controller.sharing.screen == .refused)
        #expect(try await !takesInput(harness))

        controller.sharing.screenServices.check = ScreenAccessCheck { .worked }
        await controller.checkScreen()

        let picture = try await harness.awaitNextSurfaceOutcome()
        #expect(picture.requestID == nil)
        #expect(shownDisplay(picture)?.displayID == 1)
        #expect(try await takesInput(harness))
    }

    @Test("Black Screens wait for a late first picture [control:host-first-picture-black]")
    func blackScreensWaitForThePicture() async throws {
        var release: Task<Void, any Error>?
        let rig = try await BlackScreensRig.start { rig in
            let controller = rig.harness.controller
            controller.firstPictureTime = .milliseconds(20)
            await rig.harness.captureSource.holdNextStart()
            release = Task {
                try await waitUntilMain { controller.activeSessionWelcomeSent }
                try await Task.sleep(for: .milliseconds(50))
                #expect(rig.helper.log.isEmpty)
                await rig.harness.captureSource.releaseHeldStart()
            }
        }
        defer { rig.stop() }
        try await release?.value
        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "show"])
    }

    @Test(
        "A picture that the phone chose in the wait starts Black Screens [control:host-first-picture-black-choice]"
    )
    func chosenPictureStartsBlackScreens() async throws {
        var choice: Task<Void, any Error>?
        let rig = try await BlackScreensRig.start { rig in
            let controller = rig.harness.controller
            controller.firstPictureTime = .milliseconds(20)
            await rig.harness.captureSource.holdNextStart()
            choice = Task {
                try await waitUntilMain { controller.activeSessionWelcomeSent }
                try await rig.harness.send(.selectDisplay(requestID: UUID(), displayID: 2))
            }
        }
        defer { rig.stop() }
        try await choice?.value
        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "show"])

        await rig.harness.captureSource.releaseHeldStart()
        _ = try await rig.harness.awaitMessage(displayList)
        #expect(try await rig.messagesUntilPong().isEmpty)
        #expect(rig.helper.log == ["start 0", "show"])
    }

    @Test("A phone that turns Black Screens off in the wait keeps them off [control:host-first-picture-black-off]")
    func offInTheWaitStaysOff() async throws {
        var choice: Task<Void, any Error>?
        let rig = try await BlackScreensRig.start { rig in
            let controller = rig.harness.controller
            controller.firstPictureTime = .milliseconds(20)
            await rig.harness.captureSource.holdNextStart()
            choice = Task {
                try await waitUntilMain { controller.activeSessionWelcomeSent }
                try await rig.harness.send(.blackScreens(.set(requestID: UUID(), isOn: false)))
                try await waitUntilMain { !controller.surfaceState.owesBlackScreens }
                await rig.harness.captureSource.releaseHeldStart()
            }
        }
        defer { rig.stop() }
        try await choice?.value
        #expect(try await !rig.messagesUntilPong().contains(.state(isOn: true)))
        #expect(rig.helper.log.isEmpty)
    }

    @Test("A request for Black Screens that fails in the wait keeps the setting [control:host-first-picture-black-on]")
    func onInTheWaitKeepsTheSetting() async throws {
        var choice: Task<Void, any Error>?
        let rig = try await BlackScreensRig.start { rig in
            let controller = rig.harness.controller
            controller.firstPictureTime = .milliseconds(20)
            #expect(controller.blackScreens?.hideLimit == .seconds(3))
            controller.blackScreens?.hideLimit = .milliseconds(150)
            await rig.harness.captureSource.holdNextStart()
            choice = Task {
                try await waitUntilMain { controller.activeSessionWelcomeSent }
                try await rig.harness.send(.blackScreens(.set(requestID: UUID(), isOn: true)))
                try await waitUntilMain { rig.helper.log == ["start 0", "end"] }
                await rig.harness.captureSource.releaseHeldStart()
            }
        }
        defer { rig.stop() }
        try await choice?.value
        while try await rig.nextMessage() != .state(isOn: true) {}
        #expect(rig.helper.log == ["start 0", "end", "start 0", "show"])
    }

    enum NoPicture: CaseIterable { case refusedAtOnce, refusedLate, stopped }

    @Test(
        "With no picture, the screens stay normal until one works [control:host-first-picture-black-none]",
        arguments: NoPicture.allCases
    )
    func noPictureKeepsNormalScreens(cause: NoPicture) async throws {
        let rig = try await BlackScreensRig.start { rig in
            let (controller, source) = (rig.harness.controller, rig.harness.captureSource)
            guard cause != .stopped else {
                controller.surfaceState.isCaptureSuppressedByUserStop = true
                return
            }
            await source.holdNextStart(throwing: .screenRecordingPermissionDenied)
            controller.firstPictureTime = cause == .refusedLate ? .milliseconds(50) : .seconds(20)
            Task {
                await source.awaitHeldStart()
                try? await waitUntilMain { cause == .refusedAtOnce || controller.activeSessionWelcomeSent }
                await source.releaseHeldStart()
            }
        }
        defer { rig.stop() }
        #expect(try await rig.messagesUntilPong().isEmpty)
        #expect(rig.helper.log.isEmpty)

        try await rig.harness.send(.selectDisplay(requestID: UUID(), displayID: 1))
        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "show"])
    }
}
