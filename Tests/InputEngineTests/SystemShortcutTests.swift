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
