import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("Client Password Input View and AutoFill", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientPasswordInputTests {
    @Test(
        "PhonePasswordInputView enforces AutoFill traits and zero secret retention [control:client-password-autofill]"
    )
    func passwordInputViewConfigAndStreaming() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }

        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, isPassword: true, cursor: nil))
        #expect(store.isAutoPasswordInputWanted)
        #expect(store.isPasswordInputActive)
        #expect(store.keyboardResponderMode == .phonePassword)
        #expect(store.activePasswordInputKind == .password)

        let field = PhonePasswordInputView(store: store)
        #expect(field.isSecureTextEntry)
        #expect(field.textContentType == .password)
        #expect(field.autocorrectionType == .no)
        #expect(field.autocapitalizationType == .none)
        #expect(field.spellCheckingType == .no)
        #expect(field.smartQuotesType == .no)
        #expect(field.smartDashesType == .no)
        #expect(field.smartInsertDeleteType == .no)
        #expect(field.inlinePredictionType == .no)
        #expect(field.writingToolsBehavior == .none)
        #expect(field.alpha == 1)
        #expect(!field.isHidden)
        #expect(field.frame.width >= PasswordInputBarPlace.minFieldWidth)
        #expect(field.frame.height >= PasswordInputBarPlace.minFieldHeight)
        #expect(field.accessibilityValue == nil)

        store.toggleOnScreenModifier(.shift)
        field.text = "My-AutoFill-Secret!99"
        field.sendActions(for: .editingChanged)
        #expect(field.text?.isEmpty == true)
        #expect(field.accessibilityValue == nil)
        #expect(store.screenState.passwordSentCount == 1)

        field.deleteBackward()
        #expect(!field.textFieldShouldReturn(field))

        let savedPasteboard = UIPasteboard.general.string
        defer { UIPasteboard.general.string = savedPasteboard }
        UIPasteboard.general.string = "pasted\r\npass"
        field.paste(nil)
        #expect(field.text?.isEmpty == true)
        #expect(store.screenState.passwordSentCount == 2)

        try await ClientCareTestSupport.waitUntilCareCondition {
            let events = await transport.sentInputEvents
            return events.contains(.typedText("My-AutoFill-Secret!99"))
                && events.contains(.typedText("pastedpass"))
        }
        let sentEvents = await transport.sentInputEvents
        #expect(sentEvents.contains(.typedText("My-AutoFill-Secret!99")))
        #expect(!sentEvents.contains(.typedText("MY-AUTOFILL-SECRET!99")))
        #expect(sentEvents.contains(.key(scancode: MacKeycodeMap.deleteBackward, isDown: true, modifiers: [])))
        #expect(sentEvents.contains(.key(scancode: MacKeycodeMap.returnKey, isDown: true, modifiers: [])))
        #expect(sentEvents.contains(.typedText("pastedpass")))
    }

    @Test("A password field opens the bar, and with an older Mac it shows the message [control:password-bar-shows]")
    func passwordFieldOpensTheBar() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, isPassword: true, cursor: nil))
        store.passwordFillState.hostState = PasswordFillStatePayload(
            isEnabled: true, isConfigured: true, isSecureInputActive: true
        )
        store.handleIncomingMacPrompt(.password)
        #expect(store.isPasswordInputActive && store.showsPasswordBarQuickRow)
        #expect(store.inputBlockReason == nil && store.shownKinds.isEmpty)
        await store.disconnect(reason: "test complete")

        let (older, _) = try await ClientCareTestSupport.makeConnectedCareStore(
            features: .v1Baseline.subtracting([.passwordTextFocus])
        )
        older.handleIncomingInputBlock(.passwordField)
        #expect(!older.isPasswordInputActive && older.blockedPanel == nil)
        #expect(older.shownKinds == [.passwordField])
        await older.disconnect(reason: "test complete")
    }

    @Test(
        "A password field opens the bar also with Automatic Keyboard off [control:password-bar-no-setting]",
        arguments: [true, false]
    )
    func passwordBarFollowsNoSetting(hasHardwareKeyboard: Bool) async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.hardwareKeyboardChanged(isConnected: hasHardwareKeyboard)
        store.screenState.isAutomaticKeyboardOn = false
        let closed = ScreenSetup(model: .touch, view: .full, isKeyboardShown: false, keyboard: .phone)
        store.applyScreenSetup(closed)

        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, isPassword: true, cursor: nil))
        await store.keyboardFollow.settling?.value
        #expect(store.isPasswordInputActive && store.keyboardResponderMode == .phonePassword)
        #expect(store.shownKeyboard == (hasHardwareKeyboard ? nil : .phone))
        #expect(store.screenSetup == closed)

        store.handleIncomingTextFocus(nil)
        await store.keyboardFollow.settling?.value
        #expect(!store.isPasswordInputActive && store.shownKeyboard == nil)
        #expect(store.screenSetup == closed)
        await store.disconnect(reason: "test complete")
    }

    @Test("Manual password bar switches between Password, Username, and Code, and closes on legacy block")
    func manualPasswordBarKindsAndLifecycle() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }

        #expect(store.canOpenManualPasswordInput)
        #expect(!store.isPasswordInputActive)

        store.openManualPasswordInput(kind: .username)
        #expect(store.isPasswordInputActive)
        #expect(store.activePasswordInputKind == .username)

        let field = PhonePasswordInputView(store: store)
        #expect(!field.isSecureTextEntry)
        #expect(field.textContentType == .username)

        store.setManualPasswordInputKind(.oneTimeCode)
        field.sync(store: store, kind: store.activePasswordInputKind)
        #expect(!field.isSecureTextEntry)
        #expect(field.textContentType == .oneTimeCode)
        #expect(field.keyboardType == .asciiCapableNumberPad)

        store.setManualPasswordInputKind(.password)
        field.sync(store: store, kind: store.activePasswordInputKind)
        #expect(field.isSecureTextEntry)
        #expect(field.textContentType == .password)

        store.handleIncomingTextFocus(TextFocus(field: 9, isOneLine: true, isPassword: true, cursor: nil))
        store.setManualPasswordInputKind(.username)
        #expect(store.activePasswordInputKind == .password)

        store.handleIncomingInputBlock(.passwordField)
        #expect(!store.isPasswordInputActive)
        #expect(!store.canOpenManualPasswordInput)

        store.handleIncomingInputBlock(nil)
        store.openManualPasswordInput(kind: .password)
        #expect(store.isPasswordInputActive)
        store.closeManualPasswordInput()
        #expect(!store.screenState.isManualPasswordInputOpen)
    }

    @Test("Password sanitization strips CR and LF without altering symbols")
    func passwordPasteSanitization() {
        #expect(PhonePasswordInputView.sanitizePastedPassword("a!@#\r\nb\nc\r") == "a!@#bc")
        #expect(PhonePasswordInputView.sanitizePastedPassword("\r\n").isEmpty)
    }

    @Test("typePasswordOnPhone never flashes Sent when input cannot be enqueued [control:password-sent-truthful]")
    func passwordBarDoesNotFlashSentWhenUnfocused() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }

        store.handleIncomingTextFocus(TextFocus(field: 11, isOneLine: true, isPassword: true, cursor: nil))
        await store.updateWorkspaceFocus(false, reason: .workspaceBlurred)?.value
        #expect(!store.isWorkspaceFocused)

        let beforeCount = store.screenState.passwordSentCount
        let sent = store.typePasswordOnPhone([.type("DroppedSecret!")])
        #expect(!sent)
        #expect(store.screenState.passwordSentCount == beforeCount)
        let sentEvents = await transport.sentInputEvents
        #expect(!sentEvents.contains(.typedText("DroppedSecret!")))

        await store.updateWorkspaceFocus(true)?.value
        let sentFocused = store.typePasswordOnPhone([.type("DeliveredSecret!")])
        #expect(sentFocused)
        #expect(store.screenState.passwordSentCount == beforeCount + 1)
        try await ClientCareTestSupport.waitUntilCareCondition {
            await transport.sentInputEvents.contains(.typedText("DeliveredSecret!"))
        }
    }

    @Test("Queued password chunks drop when App Lock or input block activates before flush")
    func queuedPasswordChunksDropOnAppLockAndInputBlock() async throws {
        let suiteName = "vetro.test.password-queue.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let lockController = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(
            defaults: defaults,
            pauseFirstInput: true,
            lockController: lockController
        )
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)
            #expect(store.faceIDLockController.enableLock())
            store.handleIncomingTextFocus(TextFocus(field: 21, isOneLine: true, isPassword: true, cursor: nil))
            #expect(store.isPasswordInputActive)

            #expect(store.typePasswordOnPhone([.type("FirstChunk")]))
            await transport.waitUntilFirstInputPaused()
            #expect(store.typePasswordOnPhone([.type("SecondSecretAfterLock")]))

            let backgroundTask = store.applyScenePhaseChangeSynchronously(.background)
            #expect(store.faceIDLockController.isLocked)

            await transport.resumeFirstInput()
            await backgroundTask?.value
            await store.sendQueueTail?.value

            let sent = await transport.sentInputEvents
            #expect(sent.contains(.typedText("FirstChunk")))
            #expect(!sent.contains(.typedText("SecondSecretAfterLock")))
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Queued password chunks drop on Mac field switch without backgrounding while manual entry works")
    func queuedPasswordChunksDropOnFieldSwitchAndPreserveManualEntry() async throws {
        let suiteName = "vetro.test.password-field-switch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(
            defaults: defaults,
            pauseFirstInput: true
        )
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)
            store.handleIncomingTextFocus(TextFocus(field: 21, isOneLine: true, isPassword: true, cursor: nil))

            #expect(store.typePasswordOnPhone([.type("Field21First")]))
            await transport.waitUntilFirstInputPaused()
            #expect(store.typePasswordOnPhone([.type("Field21LeakedTo22")]))

            store.handleIncomingTextFocus(TextFocus(field: 22, isOneLine: true, isPassword: false, cursor: nil))
            await transport.resumeFirstInput()
            await store.sendQueueTail?.value

            let sentAfterSwitch = await transport.sentInputEvents
            #expect(sentAfterSwitch.contains(.typedText("Field21First")))
            #expect(!sentAfterSwitch.contains(.typedText("Field21LeakedTo22")))

            store.handleIncomingTextFocus(nil)
            store.openManualPasswordInput(kind: .password)
            #expect(store.typePasswordOnPhone([.type("ManualSecret")]))
            await store.sendQueueTail?.value
            #expect(await transport.sentInputEvents.contains(.typedText("ManualSecret")))
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }
}
