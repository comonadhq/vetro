import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing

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
        let engine = InputEngine(injector: injector, permissionChecker: checker)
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
        let exposeEngine = InputEngine(injector: exposeInjector, permissionChecker: AlwaysTrustedChecker())
        try await exposeEngine.handleInput(.systemAction(.appExpose), sessionPhase: activePhase)
        #expect(exposeInjector.recordedActions() == [
            .key(scancode: 125, isDown: true, modifiers: [.control]),
            .key(scancode: 125, isDown: false, modifiers: [.control]),
            .modifierFlags([])
        ])

        let desktopInjector = ShortcutRecordingInjector()
        let desktopEngine = InputEngine(injector: desktopInjector, permissionChecker: AlwaysTrustedChecker())
        try await desktopEngine.handleInput(.systemAction(.showDesktop), sessionPhase: activePhase)
        #expect(desktopInjector.recordedActions() == [
            .key(scancode: 103, isDown: true, modifiers: []),
            .key(scancode: 103, isDown: false, modifiers: [])
        ])

        #expect(SystemShortcutTable.systemShortcut(for: .showApps) == nil)
        let appsInjector = ShortcutRecordingInjector()
        let appsEngine = InputEngine(injector: appsInjector, permissionChecker: AlwaysTrustedChecker())
        try await appsEngine.handleInput(.systemAction(.showApps), sessionPhase: activePhase)
        #expect(appsInjector.recordedActions() == [.openAppsView])

        let newActions: [SystemAction] = [.appExpose, .showDesktop, .showApps]
        let viewOnlyPhase = SessionPhase.active(peerID: "c1", inputEnabled: false, activeDisplayID: 1)
        for action in newActions {
            let viewOnlyInjector = ShortcutRecordingInjector()
            let viewOnlyEngine = InputEngine(injector: viewOnlyInjector, permissionChecker: AlwaysTrustedChecker())
            await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                try await viewOnlyEngine.handleInput(.systemAction(action), sessionPhase: viewOnlyPhase)
            }
            #expect(viewOnlyInjector.recordedActions().isEmpty)

            let untrustedInjector = ShortcutRecordingInjector()
            let untrustedEngine = InputEngine(injector: untrustedInjector, permissionChecker: NeverTrustedChecker())
            await #expect(throws: InputEngineError.accessibilityPermissionMissing) {
                try await untrustedEngine.handleInput(.systemAction(action), sessionPhase: activePhase)
            }
            #expect(untrustedInjector.recordedActions().isEmpty)

            let localDisabledInjector = ShortcutRecordingInjector()
            let localDisabledEngine = InputEngine(
                injector: localDisabledInjector,
                permissionChecker: AlwaysTrustedChecker()
            )
            await localDisabledEngine.setInputEnabled(false)
            await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                try await localDisabledEngine.handleInput(.systemAction(action), sessionPhase: activePhase)
            }
            #expect(localDisabledInjector.recordedActions().isEmpty)

            let preHandshakeInjector = ShortcutRecordingInjector()
            let preHandshakeEngine = InputEngine(
                injector: preHandshakeInjector,
                permissionChecker: AlwaysTrustedChecker()
            )
            await #expect(throws: InputEngineError.sessionInactive) {
                try await preHandshakeEngine.handleInput(.systemAction(action), sessionPhase: .awaitingHandshake)
            }
            #expect(preHandshakeInjector.recordedActions().isEmpty)
        }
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
        #expect(SystemShortcutTable.systemShortcut(for: .showApps) == nil)
    }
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
