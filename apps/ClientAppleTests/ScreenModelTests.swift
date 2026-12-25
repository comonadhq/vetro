import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("Screen Models and Views", .serialized, .timeLimit(.minutes(1)))
struct ScreenModelTests {
    @Test(
        "One gesture has one result for each model and surface [control:screen-model-gesture-table]",
        arguments: [
            (ScreenModel.pointer, ScreenSurface.picture, FingerRouting.movesPointer),
            (.pointer, .trackpad, .movesPointer),
            (.touch, .picture, .touchesPicture),
            (.touch, .trackpad, .movesPointer)
        ]
    )
    func routing(model: ScreenModel, surface: ScreenSurface, expected: FingerRouting) {
        for view in ScreenView.allCases {
            for isKeyboardShown in [true, false] {
                let setup = ScreenSetup(model: model, view: view, isKeyboardShown: isKeyboardShown)
                #expect(setup.routing(on: surface) == expected)
            }
        }
    }

    @Test("Each tool changes one thing and keeps the rest [control:screen-tool-changes-one-thing]")
    func toolsChangeOneThing() {
        let start = ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
        #expect(start.selecting(.pointer) == ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        #expect(start.selecting(.touch) == start)
        #expect(start.selecting(.split) == ScreenSetup(model: .touch, view: .split, isKeyboardShown: false))
        #expect(start.selecting(.split).selecting(.split) == start)
        #expect(start.selecting(.keyboard) == ScreenSetup(model: .touch, view: .full, isKeyboardShown: true))
        #expect(start.selecting(.windows) == start)
        var playing = start.selecting(.split).selecting(.keyboard)
        playing.hasGamepad = true
        #expect(ScreenTool.allCases.filter(playing.isActive) == [.touch])
        #expect(playing.selecting(.split) == start.selecting(.split).selecting(.keyboard))
        #expect(playing.selecting(.keyboard) == start.selecting(.split).selecting(.keyboard))
        for tool in ScreenTool.allCases {
            #expect(!playing.selecting(tool).hasGamepad)
        }
        #expect(playing.forHardwareInput.hasGamepad)
        #expect(start.selecting(.mac) == start)
    }

    @Test("A model or view change releases a held drag [control:screen-model-release]", arguments: [
        ScreenTool.pointer, .split
    ], TouchedMac.allCases)
    func changeReleasesHeldDrag(tool: ScreenTool, mac: TouchedMac) async throws {
        let (store, transport) = try await FullScreenTrackpadModeTests().makeConnectedStore(mac: mac)
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.applyScreenSetup(.touchFull)
        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        #expect(store.pictureTouchEngine.isDragging)

        store.selectScreenTool(tool)
        await store.sendQueueTail?.value

        #expect(store.pictureTouchEngine.isDragging == false)
        let buttons = await transport.sentInputEvents.compactMap { event -> Bool? in
            guard case let .pointerButton(.left, isDown, _, _) = event else { return nil }
            return isDown
        }
        #expect(buttons == [true, false])
    }

    @Test("Each Mac keeps its own model and view [control:screen-setup-per-mac]")
    func setupIsStoredForEachMac() throws {
        let suite = "vetro.tests.screen-setup"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults: defaults)

        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: true)
        #expect(store.screenSetup == ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.selectScreenTool(.split)
        store.swapKeyboard(to: .phone)

        store.activeConnectedHostPublicKeyHex = "laptop"
        store.startScreen(isPad: false)
        #expect(store.screenSetup == ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))

        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: true)
        #expect(store.screenSetup == ScreenSetup(
            model: .touch, view: .split, isKeyboardShown: false, keyboard: .phone
        ))
    }

    @Test("A setup that an older version saved opens the Mac keyboard")
    func olderSetupOpensTheMacKeyboard() throws {
        let suite = "vetro.tests.older-screen-setup"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("pointer.split.keyboard", forKey: "uk.co.comonad.vetro.client.screenSetup.studio")
        #expect(ScreenSetupPreference.load(hostKey: "studio", from: defaults)
            == ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true, keyboard: .mac))
    }

    @Test("A hardware keyboard opens Full and gives the old view back [control:screen-hardware-input]")
    func hardwareInputOpensFullAndReturns() {
        let store = makeStore(defaults: nil)
        let split = ScreenSetup(model: .touch, view: .split, isKeyboardShown: true)
        store.applyScreenSetup(split)

        store.hardwareInputChanged(isConnected: true)
        #expect(store.screenSetup == ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == split)

        store.hardwareInputChanged(isConnected: true)
        store.selectScreenTool(.split)
        let chosen = store.screenSetup
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == chosen)
        #expect(chosen.view == .split)
    }

    @Test("With a mouse, the choice of the keyboard keeps the old view [control:keyboard-choice-with-mouse]")
    func keyboardChoiceKeepsTheOldView() throws {
        let suite = "vetro.tests.keyboard-with-mouse"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults: defaults)
        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: true)
        store.selectScreenTool(.split)
        store.hardwareInputChanged(isConnected: true)
        store.swapKeyboard(to: .phone)

        let split = ScreenSetup(model: .touch, view: .split, isKeyboardShown: false, keyboard: .phone)
        #expect(store.screenSetup.view == .full)
        #expect(ScreenSetupPreference.load(hostKey: "studio", from: defaults) == split)
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == split)
    }

    @Test("A selected view stays when a mouse wakes [control:screen-hardware-keeps-choice]")
    func selectedViewSurvivesASecondHardwareEvent() {
        let store = makeStore(defaults: nil)
        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: true)
        store.hardwareInputChanged(isConnected: true)
        store.selectScreenTool(.split)
        let split = ScreenSetup(model: .touch, view: .split, isKeyboardShown: false)

        store.hardwareInputChanged(isConnected: true)
        #expect(store.screenSetup == split)

        store.activeConnectedHostPublicKeyHex = "laptop"
        store.startScreen(isPad: false)
        #expect(store.screenSetup == ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
    }

    @Test("Pointer or Touch with a keyboard keeps Split View for later [control:screen-hardware-keeps-split]")
    func touchWithAKeyboardKeepsSplitView() throws {
        let suite = "vetro.tests.hardware-touch"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults: defaults)
        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: false)
        store.hardwareInputChanged(isConnected: true)

        store.selectScreenTool(.touch)

        let kept = ScreenSetup(model: .touch, view: .split, isKeyboardShown: true)
        #expect(store.screenSetup == ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        #expect(ScreenSetupPreference.load(hostKey: "studio", from: defaults) == kept)
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == kept)
    }

    private func makeStore(defaults: UserDefaults?) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
    }
}
