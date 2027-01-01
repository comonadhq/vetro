import ApplicationServices
import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension HostPasswordFillTests {
    @Test("Focus theft, PID-only recipients, and distinct same-window fields refuse fill with 0 keys")
    func focusTheftAndSameAppFieldChangeRefuseFill() async throws {
        let pidOnly = FocusedPasswordRecipient(processID: 55)
        #expect(!pidOnly.hasVerifiedIdentity)
        #expect(!pidOnly.matches(pidOnly))
        let fieldA = FocusedPasswordRecipient(processID: 55, window: .synthetic("w"), field: .synthetic("a"))
        let fieldB = FocusedPasswordRecipient(processID: 55, window: .synthetic("w"), field: .synthetic("b"))
        #expect(!fieldA.matches(fieldB))

        let recipientBox = MutableRecipientBox(FocusedPasswordRecipient(
            processID: 12,
            window: .synthetic("win-other"),
            field: .synthetic("field-other")
        ))
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = MutablePromptBox(OpenMacPrompt(prompt: .password, window: 410, ownerPID: 7))
        harness.controller.macPromptFinder = finder
        harness.controller.focusedPasswordRecipientReader = { recipientBox.current }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: "Bound-Secret-88!", enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .systemPrompt, on: harness) ==
            .refusedNotReady)

        recipientBox.set(FocusedPasswordRecipient(
            processID: 7,
            window: .synthetic("win-prompt"),
            field: .synthetic("field-prompt")
        ))
        let promptChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        recipientBox.set(FocusedPasswordRecipient(
            processID: 12,
            window: .synthetic("win-other"),
            field: .synthetic("field-other")
        ))
        #expect(try await approveAndSubmit(promptChallenge, on: harness).status == .refusedTargetChanged)
        #expect(harness.injector.count() == 0)

        finder.set(nil)
        recipientBox.set(pidOnly)
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .secureField, on: harness) ==
            .refusedNotReady)

        recipientBox.set(fieldA)
        let fieldChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .secureField,
            on: harness
        )
        recipientBox.set(fieldB)
        #expect(try await approveAndSubmit(fieldChallenge, on: harness).status == .refusedTargetChanged)
        #expect(harness.injector.count() == 0)
    }

    @Test("SecureField request bound to focused system prompt still submits Return and welcome sends prompt first")
    func boundSystemPromptSubmitsReturnAndWelcomeSendsPromptBeforeFillState() async throws {
        let recipientBox = MutableRecipientBox(FocusedPasswordRecipient(
            processID: 44,
            window: .synthetic("win-agent"),
            field: .synthetic("field-agent")
        ))
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = MutablePromptBox(
            OpenMacPrompt(prompt: .password, window: 444, ownerPID: 44)
        )
        harness.controller.focusedPasswordRecipientReader = { recipientBox.current }
        try await harness.controller.enableRemoteUnlock(password: "System-Pass-44!", enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        try await harness.sendHello()
        _ = try await harness.awaitNextSurfaceOutcome()
        #expect(try await awaitPromptBeforePasswordFillState(on: harness))

        let challenge = try await requestPromptFillChallenge(requestID: UUID(), target: .secureField, on: harness)
        #expect(challenge.target == .systemPrompt)
        let result = try await approveAndSubmit(challenge, on: harness)
        #expect(result.status == .filled)
        #expect(harness.injector.recordedActions().contains(.key(
            scancode: HostUnlockPasswordTyper.returnKeyScancode,
            isDown: true,
            modifiers: []
        )))
    }

    @Test("Prompt fill defaults off, and switching either off or revoking erases Keychain [control:prompt-fill-erase]")
    func optInDefaultOffAndEraseOnDisableOrRevoke() async throws {
        let extraPeer = PairedPeer(
            id: "peer-other",
            name: "Other iPad",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 1001
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            extraPeers: [extraPeer]
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = MutablePromptBox(
            OpenMacPrompt(prompt: .password, window: 400, ownerPID: 400)
        )
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 400, window: .synthetic("w400"), field: .synthetic("f400"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()

        try await harness.controller.enableRemoteUnlock(password: "Secret-1!")
        #expect(harness.controller.biometricUnlock.isReady && !harness.controller.biometricUnlock.isPromptFillEnabled)
        harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .systemPrompt, on: harness) ==
            .refusedNotOptedIn)

        #expect(await harness.controller.setPromptFillEnabled(true))
        let midDisableChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        #expect(await harness.controller.setPromptFillEnabled(false))
        #expect(!harness.controller.biometricUnlock.isEnabled)
        #expect(!harness.controller.biometricUnlock.isPromptFillEnabled)
        #expect(try !harness.passwordStore.hasStoredPassword())
        #expect(try await approveAndSubmit(midDisableChallenge, on: harness).status == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)

        try await harness.controller.enableRemoteUnlock(password: "Secret-2!", enablePromptFill: true)
        #expect(await harness.controller.unlockCoordinator.setPromptFillEnabled(
            false,
            auditWriter: harness.controller.care.unlockAuditWriter
        ))
        #expect(!harness.controller.unlockCoordinator.isOptedIn)
        #expect(try !harness.passwordStore.hasStoredPassword())

        try await harness.controller.enableRemoteUnlock(password: "Secret-3!", enablePromptFill: true)
        try await harness.controller.revokePeer(extraPeer)
        #expect(!harness.controller.biometricUnlock.isEnabled)
        #expect(!harness.controller.biometricUnlock.isPromptFillEnabled)
        #expect(try !harness.passwordStore.hasStoredPassword())
    }

    @Test("Directional clipboard, permission refusal, and Skill Recorder guard [control:password-wire-and-clipboard]")
    func directionalClipboardPermissionBlockAndSkillRecorderGuard() async throws {
        #expect(SystemMacPromptFinder.openPrompt(
            among: [HostMacPromptTests.system("CoreServices/SecurityAgent.app")]
        ) { _ in true }?.prompt == .password)

        let pasteboard = FakeHostPasteboard(initialText: "initial")
        let clock = HostManualClock()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: .milliseconds(400),
                clipboardClock: clock
            )
        )
        defer { Task { await harness.stop() } }
        let finder = MutablePromptBox(nil)
        harness.controller.macPromptFinder = finder
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 500, window: .synthetic("w500"), field: .synthetic("f500"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await showFirstPicture(on: harness.controller)
        try await harness.controller.enableRemoteUnlock(password: "Secret-3!", enablePromptFill: true)
        try await harness.send(.clientActivity(.foreground))
        try await harness.send(.setClipboardSync(enabled: true, generation: 1))
        await clock.waitForSleeps(1)

        harness.powerPort.setSecureEventInputEnabled(true)
        let recorder = DesktopSkillRecorder()
        harness.controller.ask.isOn = true
        #expect(!recorder.canRecord(on: harness.controller))

        pasteboard.simulateLocalCopy("mac-secret")
        clock.advance(by: .milliseconds(400))
        await clock.waitForSleeps(2)
        #expect(harness.controller.hostClipboardSyncPausedForMac)

        let pushID1 = UUID()
        try await harness.send(.clipboardPush(requestID: pushID1, text: "iphone-password"))
        #expect(try await nextPushResult(pushID1, on: harness) == .applied && pasteboard.text == "iphone-password")

        finder.set(OpenMacPrompt(prompt: .password, window: 500, ownerPID: 500))
        let pushID2 = UUID()
        try await harness.send(.clipboardPush(requestID: pushID2, text: "admin-password"))
        #expect(try await nextPushResult(pushID2, on: harness) == .applied && pasteboard.text == "admin-password")

        finder.set(OpenMacPrompt(prompt: .permission, window: 600, ownerPID: 600))
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .systemPrompt, on: harness) ==
            .refusedNotReady)
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .secureField, on: harness) ==
            .refusedNotReady)

        harness.powerPort.setScreenLocked(true)
        let pushID3 = UUID()
        try await harness.send(.clipboardPush(requestID: pushID3, text: "blocked-by-lock"))
        #expect(try await nextPushResult(pushID3, on: harness) == .screenLocked && pasteboard.text == "admin-password")

        let leaked = harness.capturedWirePayloads().contains { payload in
            if case let .clipboardFromHost(_, _, text) = try? ControlMessage.decode(payload) {
                return text == "mac-secret"
            }
            return false
        }
        #expect(!leaked)
    }

    @Test("Password fill and text focus respect Screen Recording availability and single-window isolation")
    func passwordFillAndTextFocusRespectScreenRecordingAndWindowIsolation() async throws {
        let sharedWindow = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 42, ownerPID: 42, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            scaleFactor: 2
        )
        let observer = FakeFrontmostAppObserver()
        observer.frontmostProcessID = 99
        let recipientBox = MutableRecipientBox(FocusedPasswordRecipient(
            processID: 99,
            window: .synthetic("foreign-win"),
            field: .synthetic("foreign-field")
        ))
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            windows: [sharedWindow],
            productivityServices: HostProductivityServices(frontmostAppObserver: observer),
            waits: HostWaits().with { $0.textFocusRead = .milliseconds(5) }
        )
        defer { Task { await harness.stop() } }
        harness.controller.focusedPasswordRecipientReader = { recipientBox.current }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: "Window-Bound-42!", enablePromptFill: true)

        try await harness.send(.listWindows(requestID: UUID()))
        _ = try await harness.awaitMessage { message -> [WindowDescriptor]? in
            if case let .windowList(_, _, windows) = message { windows } else { nil }
        }
        _ = try await harness.requestSurface { .focusWindow(requestID: $0, identity: sharedWindow.descriptor.identity) }
        harness.powerPort.setSecureEventInputEnabled(true)

        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .secureField, on: harness) ==
            .refusedNotReady)

        try await refreshTextFocus(on: harness)
        #expect(harness.controller.productivity.textFocus.sent == nil)

        recipientBox.set(FocusedPasswordRecipient(
            processID: 42,
            window: .synthetic("notes-win"),
            field: .synthetic("notes-field")
        ))
        observer.frontmostProcessID = 42
        harness.screenRecordingChecker.setGranted(false)
        #expect(harness.controller.hasReadySurface)
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .secureField, on: harness) ==
            .refusedViewOnly)
        try await refreshTextFocus(on: harness)
        #expect(harness.controller.productivity.textFocus.sent == nil)

        harness.screenRecordingChecker.setGranted(true)
        harness.controller.surfaceState.activeOutcome = try SurfaceOutcome(
            requestID: nil,
            surfaceRevision: 0,
            surface: .unavailable(.screenRecordingDenied)
        )
        #expect(try await requestPromptFillRefusal(requestID: UUID(), target: .secureField, on: harness) ==
            .refusedViewOnly)
    }

    private func refreshTextFocus(on harness: BiometricUnlockTestHarness) async throws {
        try harness.controller.textFocusMayHaveChanged(
            sessionID: #require(harness.controller.activeSessionID),
            on: #require(harness.controller.sessionArbiter)
        )
        try await waitUntilMain { harness.controller.productivity.textFocus.readTask == nil }
    }

    @Test("Focused password recipient reader rejects Accessibility elements belonging to another PID")
    func focusedRecipientRejectsMismatchedElementPID() throws {
        let ownApp = AXUIElementCreateApplication(111)
        let foreignApp = AXUIElementCreateApplication(222)

        #expect(SystemFocusedPasswordRecipientReader.resolveRecipient(
            appProcessID: 111,
            field: foreignApp,
            window: foreignApp
        ) == nil)

        let partial = try #require(SystemFocusedPasswordRecipientReader.resolveRecipient(
            appProcessID: 111,
            field: foreignApp,
            window: ownApp
        ))
        #expect(partial.processID == 111)
        #expect(partial.field == nil)
        #expect(partial.window == .element(ownApp))

        let matched = try #require(SystemFocusedPasswordRecipientReader.resolveRecipient(
            appProcessID: 111,
            field: ownApp,
            window: ownApp
        ))
        #expect(matched.field == .element(ownApp) && matched.window == .element(ownApp))
    }

    @Test("Ordinary AXTextField during Secure Input respects revoked Screen Recording")
    func ordinaryFieldDuringSecureInputRespectsLiveScreenRecording() async throws {
        let observer = FakeFrontmostAppObserver()
        observer.frontmostProcessID = 42
        let textFocus = StubTextFocusPort()
        textFocus.state.withLock {
            $0.focused = FocusedElement(
                element: AccessibilityElement(AXUIElementCreateApplication(42)),
                role: "AXTextField",
                subrole: nil,
                isEditable: true
            )
        }
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                frontmostAppObserver: observer,
                textFocusPort: textFocus
            ),
            waits: HostWaits().with { $0.textFocusRead = .milliseconds(5) }
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        harness.powerPort.setSecureEventInputEnabled(true)
        harness.screenRecordingChecker.setGranted(false)

        try await refreshTextFocus(on: harness)
        #expect(harness.controller.productivity.textFocus.sent == nil)
    }

    private func awaitPromptBeforePasswordFillState(on harness: BiometricUnlockTestHarness) async throws -> Bool {
        try await harness.send(.ping(timestampMs: 444))
        try await harness.awaitPong(timestampMs: 444)
        let messages = harness.capturedWirePayloads().compactMap { try? ControlMessage.decode($0) }
        guard let promptIndex = messages.firstIndex(of: .macPrompt(.password)),
              let stateIndex = messages.firstIndex(where: {
                  if case .passwordFill(.state) = $0 { true } else { false }
              })
        else {
            return false
        }
        return promptIndex < stateIndex
    }
}
