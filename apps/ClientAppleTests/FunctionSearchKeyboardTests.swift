import Foundation
import Testing
@testable import VetroClient

@Suite("The Keyboard Tool and the Search", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct FunctionSearchKeyboardTests {
    @Test("The two choices in Controls open different keyboards after either one closes", arguments: [
        KeyboardKind.mac, .phone
    ])
    func controlsKeepBothKeyboardChoices(lastUsed: KeyboardKind) async throws {
        try await withStore { store in
            store.hardwareKeyboardChanged(isConnected: false)
            store.applyScreenSetup(ScreenSetup(
                model: .pointer,
                view: .split,
                isKeyboardShown: false,
                keyboard: lastUsed
            ))
            let root = WorkspaceRootView(store: store, isPadOverride: true, observesHardwareInput: false)
            let choice = try #require(root.keyboardChoice)
            #expect(choice.isPad)
            #expect(choice.target != lastUsed)
            choice.perform()
            #expect(store.shownKeyboard == (lastUsed == .phone ? .mac : .phone))
        }
    }

    @Test(
        "With a hardware keyboard, the Keyboard tool opens the Mac keys [control:hardware-keyboard-tool]",
        arguments: [true, false], [true, false]
    )
    func keyboardToolOpensTheMacKeys(isShownBefore: Bool, hasGamepad: Bool) async throws {
        try await withStore { store in
            store.applyScreenSetup(ScreenSetup(
                model: .pointer, view: .split, isKeyboardShown: isShownBefore, keyboard: .phone, hasGamepad: hasGamepad
            ))
            store.screenState.hasHardwareKeyboard = true
            #expect(store.keyboardAlternative == nil)
            #expect(store.shownKeyboard == nil)
            #expect(!store.shownScreenSetup.isActive(.keyboard))
            store.selectScreenTool(.keyboard)
            #expect(!store.screenSetup.hasGamepad)
            #expect(store.shownKeyboard == .mac)
            #expect(store.shownScreenSetup.isActive(.keyboard))
            store.selectScreenTool(.keyboard)
            #expect(store.shownKeyboard == nil)
        }
    }

    @Test(
        "Dictation in the search opens the Mac keys, which have its microphone [control:search-dictation-keys]",
        arguments: [true, false], [true, false]
    )
    func dictationOpensTheMacKeys(isShownBefore: Bool, hasHardwareKeyboard: Bool) async throws {
        try await withStore { store in
            store.applyScreenSetup(ScreenSetup(
                model: .pointer, view: .split, isKeyboardShown: isShownBefore, keyboard: .phone
            ))
            store.screenState.hasHardwareKeyboard = hasHardwareKeyboard
            let root = WorkspaceRootView(store: store, observesHardwareInput: false)
            root.openHome(of: FunctionHit(function: .dictation, mac: nil, block: nil))
            #expect(store.shownKeyboard == .mac)
        }
    }

    @Test(
        "Device Keyboard in the search closes the speed card, which hides its button [control:search-closes-speed-card]"
    )
    func deviceKeyboardClosesTheSpeedCard() async throws {
        try await withStore { store in
            store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
            store.screenState.isSpeedCardOpen = true
            let root = WorkspaceRootView(store: store, observesHardwareInput: false)
            root.openHome(of: FunctionHit(function: .deviceKeyboard, mac: nil, block: nil))
            #expect(!store.screenState.isSpeedCardOpen)
            #expect(store.screenSetup.isKeyboardShown)
        }
    }

    private func withStore(_ body: @MainActor (WorkspaceStore) async throws -> Void) async throws {
        let suite = "vetro.test.search-keyboard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
        try await body(fixture.store)
        await fixture.store.disconnect(reason: "test complete")
    }
}
