import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
#if os(macOS)
    import CoreGraphics
#endif

@Suite("System Shortcut Table and Key Event Injection")
struct SystemShortcutTests {
    struct ShortcutExpectation: Sendable {
        let action: SystemAction
        let scancode: UInt16
        let modifiers: KeyModifiers
    }

    private static let baselineCases: [ShortcutExpectation] = [
        ShortcutExpectation(action: .missionControl, scancode: 126, modifiers: [.control]),
        ShortcutExpectation(action: .spaceLeft, scancode: 123, modifiers: [.control]),
        ShortcutExpectation(action: .spaceRight, scancode: 124, modifiers: [.control]),
        ShortcutExpectation(action: .spotlight, scancode: 49, modifiers: [.command]),
        ShortcutExpectation(action: .appSwitcher, scancode: 48, modifiers: [.command])
    ]

    @Test(
        "System actions inject key events from the shortcut table [control:system-shortcut-table]",
        arguments: Self.baselineCases
    )
    func systemActionsInjectExpectedKeyEvents(expected: ShortcutExpectation) async throws {
        let injector = ShortcutRecordingInjector()
        let checker = AlwaysTrustedChecker()
        let engine = makeShortcutEngine(injector: injector, permissionChecker: checker)
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(.systemAction(expected.action), sessionPhase: activePhase)

        #expect(injector.recordedActions() == [
            .key(scancode: expected.scancode, isDown: true, modifiers: expected.modifiers),
            .key(scancode: expected.scancode, isDown: false, modifiers: expected.modifiers),
            .modifierFlags([])
        ])
    }

    @Test(
        "App Expose, Show Desktop, and Apps inject through the gate [control:system-shortcut-new-actions]"
    )
    func newSwipeSystemActionsInjectAndRespectGate() async throws {
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        let exposeInjector = ShortcutRecordingInjector()
        let exposeEngine = makeShortcutEngine(injector: exposeInjector)
        try await exposeEngine.handleInput(.systemAction(.appExpose), sessionPhase: activePhase)
        #expect(exposeInjector.recordedActions() == [
            .key(scancode: 125, isDown: true, modifiers: [.control]),
            .key(scancode: 125, isDown: false, modifiers: [.control]),
            .modifierFlags([])
        ])

        let desktopInjector = ShortcutRecordingInjector()
        let desktopEngine = makeShortcutEngine(injector: desktopInjector)
        try await desktopEngine.handleInput(.systemAction(.showDesktop), sessionPhase: activePhase)
        #expect(desktopInjector.recordedActions() == [
            .key(scancode: 103, isDown: true, modifiers: []),
            .key(scancode: 103, isDown: false, modifiers: [])
        ])

        #expect(SystemShortcutTable.systemShortcut(for: .showApps) == nil)
        let appsInjector = ShortcutRecordingInjector()
        let appsEngine = makeShortcutEngine(injector: appsInjector)
        try await appsEngine.handleInput(.systemAction(.showApps), sessionPhase: activePhase)
        #expect(appsInjector.recordedActions() == [.openAppsView])

        let viewOnlyPhase = SessionPhase.active(peerID: "c1", inputEnabled: false, activeDisplayID: 1)
        let viewOnlyInjector = ShortcutRecordingInjector()
        let viewOnlyEngine = makeShortcutEngine(injector: viewOnlyInjector)
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await viewOnlyEngine.handleInput(.systemAction(.showApps), sessionPhase: viewOnlyPhase)
        }
        #expect(viewOnlyInjector.recordedActions().isEmpty)

        let untrustedInjector = ShortcutRecordingInjector()
        let untrustedEngine = makeShortcutEngine(
            injector: untrustedInjector,
            permissionChecker: NeverTrustedChecker()
        )
        await #expect(throws: InputEngineError.accessibilityPermissionMissing) {
            try await untrustedEngine.handleInput(.systemAction(.showApps), sessionPhase: activePhase)
        }
        #expect(untrustedInjector.recordedActions().isEmpty)

        let localDisabledInjector = ShortcutRecordingInjector()
        let localDisabledEngine = makeShortcutEngine(injector: localDisabledInjector)
        await localDisabledEngine.setInputEnabled(false)
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await localDisabledEngine.handleInput(.systemAction(.showApps), sessionPhase: activePhase)
        }
        #expect(localDisabledInjector.recordedActions().isEmpty)

        let preHandshakeInjector = ShortcutRecordingInjector()
        let preHandshakeEngine = makeShortcutEngine(injector: preHandshakeInjector)
        await #expect(throws: InputEngineError.sessionInactive) {
            try await preHandshakeEngine.handleInput(.systemAction(.showApps), sessionPhase: .awaitingHandshake)
        }
        #expect(preHandshakeInjector.recordedActions().isEmpty)
    }

    @Test("Gesture shortcut table exposes the five checked macOS shortcuts and readable labels")
    func gestureShortcutTableExposesCheckedShortcutsAndLabels() {
        #expect(
            SystemShortcutTable.gestureShortcutActions
                == [.missionControl, .appExpose, .spaceLeft, .spaceRight, .showDesktop]
        )
        let labels = SystemShortcutTable.gestureShortcutActions.compactMap { action in
            SystemShortcutTable.systemShortcut(for: action)?.displayDescription
        }
        #expect(labels == ["Control-Up", "Control-Down", "Control-Left", "Control-Right", "F11"])
    }

    #if os(macOS)
        @Test(
            "CGEventInjector keeps intrinsic flags for gesture shortcuts [control:system-shortcut-cg-flags]"
        )
        func makeKeyEventPreservesIntrinsicFlagsForGestureShortcuts() throws {
            let arrowActions: [SystemAction] = [.missionControl, .appExpose, .spaceLeft, .spaceRight]
            for action in arrowActions {
                let shortcut = try #require(SystemShortcutTable.systemShortcut(for: action))
                for isDown in [true, false] {
                    let event = try #require(
                        CGEventInjector.makeKeyEvent(
                            source: nil,
                            scancode: shortcut.scancode,
                            isDown: isDown,
                            modifiers: shortcut.modifiers
                        )
                    )
                    #expect(event.flags.contains(.maskControl))
                    #expect(event.flags.contains(.maskSecondaryFn))
                    #expect(event.flags.contains(.maskNumericPad))
                    #expect(!event.flags.contains(.maskCommand))
                    #expect(!event.flags.contains(.maskShift))
                    #expect(!event.flags.contains(.maskAlternate))
                    #expect(!event.flags.contains(.maskAlphaShift))
                }
            }

            let showDesktop = try #require(SystemShortcutTable.systemShortcut(for: .showDesktop))
            let f11Event = try #require(
                CGEventInjector.makeKeyEvent(
                    source: nil,
                    scancode: showDesktop.scancode,
                    isDown: true,
                    modifiers: showDesktop.modifiers
                )
            )
            #expect(f11Event.flags.contains(.maskSecondaryFn))
            #expect(!f11Event.flags.contains(.maskControl))
            #expect(!f11Event.flags.contains(.maskCommand))
            #expect(!f11Event.flags.contains(.maskShift))
            #expect(!f11Event.flags.contains(.maskAlternate))

            let spotlight = try #require(SystemShortcutTable.systemShortcut(for: .spotlight))
            let spaceEvent = try #require(
                CGEventInjector.makeKeyEvent(
                    source: nil,
                    scancode: spotlight.scancode,
                    isDown: true,
                    modifiers: spotlight.modifiers
                )
            )
            #expect(spaceEvent.flags.contains(.maskCommand))
            #expect(!spaceEvent.flags.contains(.maskSecondaryFn))
            #expect(!spaceEvent.flags.contains(.maskNumericPad))
        }

        @Test(
            "A key takes the Fn and keypad flags only from itself [control:system-shortcut-own-flags]",
            arguments: [
                (0x31, []), (0x00, []), (0x7E, [.maskSecondaryFn, .maskNumericPad]), (0x67, .maskSecondaryFn),
                (0x73, .maskSecondaryFn), (0x57, .maskNumericPad)
            ] as [(UInt16, CGEventFlags)]
        )
        func keyTakesFlagsOnlyFromItself(scancode: UInt16, ownFlags: CGEventFlags) throws {
            let heldArrow: CGEventFlags = [.maskSecondaryFn, .maskNumericPad, .maskShift, .maskNonCoalesced]
            for isDown in [true, false] {
                let flags = CGEventInjector.keyEventFlags(
                    ownFlags: ownFlags,
                    keyboardFlags: heldArrow,
                    modifiers: .command
                )
                let event = try #require(
                    CGEventInjector.makeKeyEvent(source: nil, scancode: scancode, isDown: isDown, modifiers: .command)
                )
                #expect(flags == ownFlags.union([.maskCommand, .maskNonCoalesced]))
                #expect(event.flags.union(.maskNonCoalesced) == flags)
            }
        }
    #endif
}

private func makeShortcutEngine(
    injector: any HIDEventInjector,
    permissionChecker: any AccessibilityPermissionChecking = AlwaysTrustedChecker()
) -> InputEngine {
    InputEngine(
        injector: injector,
        permissionChecker: permissionChecker,
        sessionSecurityChecker: UnlockedInputSecurityChecker()
    )
}

private struct NeverTrustedChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        false
    }
}

private final class ShortcutRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }
}

private struct AlwaysTrustedChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}
