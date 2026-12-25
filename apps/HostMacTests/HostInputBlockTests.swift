import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Input Block Reasons")
@MainActor
struct HostInputBlockTests {
    @Test(
        "A password field gives one reason and no input. The next input clears it [control:host-input-block-reasons]"
    )
    func passwordFieldGivesOneReasonAndClears() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision

        harness.powerPort.setSecureEventInputEnabled(true)
        for x in [0.2, 0.3, 0.4] as [Float] {
            try await sendPointerMove(x: x, revision: revision, on: harness)
        }
        try await flush(timestampMs: 1, on: harness)
        #expect(sentBlocks(harness) == [.passwordField])
        #expect(harness.injector.count() == 0)

        harness.powerPort.setSecureEventInputEnabled(false)
        try await sendPointerMove(x: 0.5, revision: revision, on: harness)
        try await flush(timestampMs: 2, on: harness)
        #expect(sentBlocks(harness) == [.passwordField, nil])
        #expect(harness.injector.count() == 1)
    }

    @Test(
        "The phone learns in 1 second, with no touch, of an open password field [control:host-input-block-watch]"
    )
    func phoneLearnsOfThePasswordFieldWithNoTouch() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        for (change, reason) in [(true, InputBlockReason.passwordField), (false, nil)] {
            harness.powerPort.setSecureEventInputEnabled(change)
            let start = ContinuousClock.now
            #expect(try await nextBlock(harness) == reason)
            #expect(.now - start < .seconds(1))
        }

        harness.powerPort.setScreenLocked(true)
        #expect(try await nextBlock(harness) == .screenLocked)
        #expect(harness.controller.currentInputBlock == .screenLocked)
        #expect(harness.injector.count() == 0)
    }

    private func nextBlock(_ harness: BiometricUnlockTestHarness) async throws -> InputBlockReason? {
        try await harness.awaitMessage { message -> InputBlockReason?? in
            if case let .inputBlock(reason) = message { .some(reason) } else { nil }
        }
    }

    @Test("The phone learns which prompt of macOS is open, one time for each change [control:host-mac-prompt]")
    func phoneLearnsOfThePrompt() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = PromptBox()
        harness.controller.macPromptFinder = finder
        _ = try await harness.awaitNextSurfaceOutcome()

        for prompt in [MacPrompt.password, .touchID, .question, nil] {
            finder.show(prompt)
            #expect(try await nextPrompt(harness) == prompt)
        }
        finder.show(.question)
        #expect(try await nextPrompt(harness) == .question)
        finder.show(.question)
        #expect(try await nextPrompt(harness) == .question)
        finder.show(.password)
        #expect(try await nextPrompt(harness) == .password)
        harness.powerPort.setScreenLocked(true)
        #expect(try await nextPrompt(harness) == nil)
        #expect(harness.injector.count() == 0)
    }

    private func nextPrompt(_ harness: BiometricUnlockTestHarness) async throws -> MacPrompt? {
        try await harness.awaitMessage { message -> MacPrompt?? in
            if case let .macPrompt(prompt) = message { .some(prompt) } else { nil }
        }
    }

    @Test(
        "Only a visible window of macOS itself is a prompt [control:mac-prompt-owner]",
        arguments: [
            ([system("Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle")], .password),
            ([system("Frameworks/LocalAuthentication.framework/Support/coreautha.bundle")], .touchID),
            ([system("CoreServices/UserNotificationCenter.app")], .question),
            ([system("CoreServices/AuthorizationPromptService.app")], .question),
            ([system("Resources/universalAccessAuthWarn.app")], .question),
            ([system("CoreServices/CoreLocationAgent.app")], .question),
            ([system("CoreServices/CoreServicesUIAgent.app")], .question),
            ([system("CoreServices/UserNotificationCenter.app"), system("A/SecurityAgent.bundle")], .password),
            ([system("A/SecurityAgent.bundle", alpha: 0)], nil),
            ([system("CoreServices/UserNotificationCenter.app", side: 4)], nil),
            ([window("/Applications/SecurityAgent.bundle/Contents/MacOS/A")], nil),
            ([system("../../Users/a/SecurityAgent.bundle")], nil),
            ([system("CoreServices/Finder.app")], nil),
            ([], nil)
        ] as [([ShownWindow], MacPrompt?)]
    )
    func onlyMacOSOwnsAPrompt(windows: [ShownWindow], prompt: MacPrompt?) {
        #expect(SystemMacPromptFinder.openPrompt(among: windows)?.prompt == prompt)
    }

    @Test("Vetro presses no button of a prompt that it names [control:mac-prompt-protected]")
    func namedPromptsAreProtected() {
        #expect(SystemMacPromptFinder.identifiers.isSubset(of: ProtectedApps.ownAnswers))
    }

    nonisolated static func system(_ bundle: String, alpha: Double = 1, side: CGFloat = 300) -> ShownWindow {
        window("/System/Library/\(bundle)/Contents/MacOS/Program", alpha: alpha, side: side)
    }

    nonisolated static func window(_ program: String, alpha: Double = 1, side: CGFloat = 300) -> ShownWindow {
        ShownWindow(number: 7, program: program, alpha: alpha, size: CGSize(width: side, height: side))
    }

    @Test("View-Only, a locked screen and a lost Accessibility permission each give their own reason")
    func eachPolicyGivesItsOwnReason() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.controller.setViewOnly(true)
        await harness.controller.setViewOnly(false)
        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        harness.accessibilityChecker.setTrusted(false)
        await harness.controller.handleAccessibilityPermissionChanged()
        try await flush(timestampMs: 3, on: harness)

        #expect(sentBlocks(harness) == [.viewOnly, nil, .screenLocked, nil, .accessibilityMissing])
    }

    @Test("A Session that starts on a locked Mac names the lock, and a locked Mac hides the password reason")
    func lockedMacNamesTheLockAtTheStart() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        harness.powerPort.setSecureEventInputEnabled(true)
        _ = try await harness.awaitNextSurfaceOutcome()
        _ = try await harness.awaitLockState()
        try await flush(timestampMs: 4, on: harness)

        #expect(sentBlocks(harness) == [.screenLocked])
    }

    @Test("A Client without the feature gets no reason")
    func olderClientGetsNoReason() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        let hello = try ControlMessage.hello(HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: .v1Baseline.subtracting(.inputBlockReasons)
        )).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: hello))
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.controller.setViewOnly(true)
        try await flush(timestampMs: 5, on: harness)

        #expect(sentBlocks(harness).isEmpty)
        #expect(try harness.capturedWirePayloads().contains(ControlMessage.setInputEnabled(false).encode()))
    }

    @Test("A stop on the Mac ends input at once, until the phone chooses a display [control:host-user-stop-input]")
    func stopOnTheMacEndsInputUntilAChoice() async throws {
        let harness = try await startTwoDisplays()
        defer { Task { await harness.stop() } }
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { !harness.controller.isCaptureActive }
        try await sendPointerMove(x: 0.2, revision: revision, on: harness)
        try await flush(timestampMs: 6, on: harness)

        #expect(await harness.controller.inputEngine.currentSurfaceState == .unavailable)
        #expect(harness.injector.count() == 0)
        #expect(sentBlocks(harness) == [.sharingStopped])

        let choice = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: choice))
        let restarted = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        try await sendPointerMove(x: 0.3, revision: restarted, on: harness)
        try await flush(timestampMs: 7, on: harness)

        #expect(sentBlocks(harness) == [.sharingStopped, nil])
        #expect(harness.injector.count() == 1)
    }

    @Test("A display change does not start the picture again after a stop [control:host-user-stop-display-change]")
    func displayChangeKeepsTheStop() async throws {
        let harness = try await startTwoDisplays()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let startsBefore = await harness.captureSource.startCallCount()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { !harness.controller.isCaptureActive }

        await harness.captureSource.setDisplays([Self.secondDisplay])
        await harness.controller.handleSystemDisplaysReconfigured()

        #expect(await harness.captureSource.startCallCount() == startsBefore)
        #expect(!harness.controller.isCaptureActive)
    }

    @Test("A reconnect of the phone does not end the stop [control:host-user-stop-reconnect]")
    func reconnectKeepsTheStop() async throws {
        let harness = try await startTwoDisplays()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let startsBefore = await harness.captureSource.startCallCount()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { !harness.controller.isCaptureActive }

        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID == nil }
        let phone = ClientQuicTransport(clientStaticKey: harness.clientKey)
        let port = try #require(harness.controller.listeningPort)
        _ = try await phone.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let hello = try ControlMessage.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await phone.sendFrame(WireFrame(channel: .control, payload: hello))
        try await waitUntilMain { harness.controller.surfaceState.lastSentInputBlock == .sharingStopped }
        let earlierDisplay = try ControlMessage.configureVirtualDisplay(
            requestID: UUID(),
            request: VirtualDisplayRequest(viewport: .defaultFallback, aspect: .viewport)
        ).encode()
        try await phone.sendFrame(WireFrame(channel: .control, payload: earlierDisplay))
        try await Task.sleep(for: .milliseconds(100))
        let startsAfterReconnect = await harness.captureSource.startCallCount()
        let stopHeld = harness.controller.surfaceState.isCaptureSuppressedByUserStop

        let choice = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        try await phone.sendFrame(WireFrame(channel: .control, payload: choice))
        try await waitUntilMain { harness.controller.isCaptureActive }

        #expect(startsAfterReconnect == startsBefore)
        #expect(stopHeld)
        #expect(await harness.captureSource.startCallCount() == startsBefore + 1)
        await phone.close()
    }

    @Test("A stop ends input also while a newer surface waits for its message [control:host-user-stop-new-surface]")
    func stopEndsInputOfANewerSurface() async throws {
        let harness = try await startTwoDisplays()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let sessionID = try #require(harness.controller.activeSessionID)
        let engine = harness.controller.inputEngine
        let newer = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        _ = await engine.commitSurface(.display(surface: newer, id: 1, bounds: .defaultBounds), token: newer)

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { !harness.controller.isCaptureActive }
        try await flush(timestampMs: 8, on: harness)

        #expect(await engine.currentSurfaceState == .unavailable)
    }

    @Test("Stop Sharing ends the picture before the slow steps of the stop [control:host-stop-ends-picture]")
    func stopSharingEndsThePictureFirst() async throws {
        let harness = try await startTwoDisplays()
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let gate = try #require(harness.controller.surfaceState.activeWelcomeGate)
        try await waitUntilMain { gate.shouldForwardPacket(isKeyframe: true) }

        _ = harness.controller.markHostingStopped()

        #expect(!gate.shouldForwardPacket(isKeyframe: true))
    }

    private static let firstDisplay = DisplayDescriptor(
        id: 1,
        name: "Built-in",
        width: 640,
        height: 360,
        scaleFactor: 2
    )
    private static let secondDisplay = DisplayDescriptor(id: 2, name: "Desk", width: 640, height: 360, scaleFactor: 1)

    private func startTwoDisplays() async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.firstDisplay, Self.secondDisplay]
        )
    }

    private func sentBlocks(_ harness: BiometricUnlockTestHarness) -> [InputBlockReason?] {
        harness.capturedWirePayloads().compactMap { payload in
            guard case let .inputBlock(reason) = try? ControlMessage.decode(payload) else {
                return nil
            }
            return .some(reason)
        }
    }

    private func sendPointerMove(
        x: Float,
        revision: UInt64,
        on harness: BiometricUnlockTestHarness
    ) async throws {
        let input = try SurfaceInput(
            surfaceRevision: revision,
            event: .pointerMove(normalizedX: x, normalizedY: 0.5)
        ).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
    }

    private func flush(timestampMs: UInt64, on harness: BiometricUnlockTestHarness) async throws {
        let ping = try ControlMessage.ping(timestampMs: timestampMs).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: ping))
        try await harness.awaitPong(timestampMs: timestampMs)
    }
}

private final class PromptBox: MacPromptFinding {
    private let state = Mutex((window: 0, prompt: MacPrompt?.none))

    func show(_ prompt: MacPrompt?) {
        state.withLock { $0 = ($0.window + 1, prompt) }
    }

    func openPrompt() -> OpenMacPrompt? {
        state.withLock { state in state.prompt.map { OpenMacPrompt(prompt: $0, window: state.window) } }
    }
}
