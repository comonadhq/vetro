import AppKit
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing

@Suite("System Media Key Table and System-Defined Event Injection")
struct SystemMediaKeyTests {
    struct MediaKeyExpectation: Sendable {
        let action: SystemAction
        let keyType: Int32
    }

    private static let mediaKeyCases: [MediaKeyExpectation] = [
        MediaKeyExpectation(action: .brightnessDown, keyType: 3),
        MediaKeyExpectation(action: .brightnessUp, keyType: 2),
        MediaKeyExpectation(action: .mediaPrevious, keyType: 18),
        MediaKeyExpectation(action: .mediaPlayPause, keyType: 16),
        MediaKeyExpectation(action: .mediaNext, keyType: 17),
        MediaKeyExpectation(action: .volumeMute, keyType: 7),
        MediaKeyExpectation(action: .volumeDown, keyType: 1),
        MediaKeyExpectation(action: .volumeUp, keyType: 0)
    ]

    @Test(
        "Media, brightness, and volume map to NX_KEYTYPE down/up [control:host-media-key-injection]",
        arguments: Self.mediaKeyCases
    )
    func mediaActionsMapAndInjectSystemDefinedKeys(expected: MediaKeyExpectation) async throws {
        #expect(SystemMediaKeyTable.mediaKeyType(for: expected.action) == expected.keyType)
        #expect(SystemShortcutTable.systemShortcut(for: expected.action) == nil)

        let injector = MediaKeyRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MediaAlwaysTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(.systemAction(expected.action), sessionPhase: activePhase)

        #expect(injector.recordedActions() == [
            .systemDefinedKey(keyType: expected.keyType, isDown: true),
            .systemDefinedKey(keyType: expected.keyType, isDown: false)
        ])

        for isDown in [true, false] {
            let cgEvent = try #require(
                CGEventInjector.makeSystemDefinedKeyEvent(keyType: expected.keyType, isDown: isDown)
            )
            let nsEvent = try #require(NSEvent(cgEvent: cgEvent))
            #expect(nsEvent.type == .systemDefined)
            #expect(nsEvent.subtype.rawValue == CGEventInjector.auxControlButtonsSubtype)
            #expect((nsEvent.data1 & 0xFFFF_0000) >> 16 == Int(expected.keyType))
            #expect((nsEvent.data1 & 0xFF00) >> 8 == Int(isDown ? 0x0A : 0x0B))
            #expect(nsEvent.data2 == -1)
        }
    }

    @Test("Baseline and swipe SystemAction values have no media key mapping")
    func nonMediaActionsReturnNilFromMediaKeyTable() {
        let nonMedia: [SystemAction] = [
            .spotlight, .missionControl, .spaceLeft, .spaceRight,
            .appSwitcher, .appExpose, .showDesktop, .showApps
        ]
        for action in nonMedia {
            #expect(SystemMediaKeyTable.mediaKeyType(for: action) == nil)
        }
    }

    @Test("Blocked Host input gates inject zero events for media, brightness, and volume actions")
    func blockedGatesInjectZeroMediaEvents() async {
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        let viewOnlyPhase = SessionPhase.active(peerID: "c1", inputEnabled: false, activeDisplayID: 1)
        let sampleActions: [SystemAction] = [.brightnessUp, .mediaPlayPause, .volumeDown]

        for action in sampleActions {
            let viewOnlyInjector = MediaKeyRecordingInjector()
            let viewOnlyEngine = InputEngine(
                injector: viewOnlyInjector,
                permissionChecker: MediaAlwaysTrustedChecker(),
                sessionSecurityChecker: UnlockedInputSecurityChecker()
            )
            await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                try await viewOnlyEngine.handleInput(.systemAction(action), sessionPhase: viewOnlyPhase)
            }
            #expect(viewOnlyInjector.recordedActions().isEmpty)

            let localDisabledInjector = MediaKeyRecordingInjector()
            let localDisabledEngine = InputEngine(
                injector: localDisabledInjector,
                permissionChecker: MediaAlwaysTrustedChecker(),
                sessionSecurityChecker: UnlockedInputSecurityChecker()
            )
            await localDisabledEngine.setInputEnabled(false)
            await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                try await localDisabledEngine.handleInput(.systemAction(action), sessionPhase: activePhase)
            }
            #expect(localDisabledInjector.recordedActions().isEmpty)

            let untrustedInjector = MediaKeyRecordingInjector()
            let untrustedEngine = InputEngine(
                injector: untrustedInjector,
                permissionChecker: MediaNeverTrustedChecker(),
                sessionSecurityChecker: UnlockedInputSecurityChecker()
            )
            await #expect(throws: InputEngineError.accessibilityPermissionMissing) {
                try await untrustedEngine.handleInput(.systemAction(action), sessionPhase: activePhase)
            }
            #expect(untrustedInjector.recordedActions().isEmpty)

            let preHandshakeInjector = MediaKeyRecordingInjector()
            let preHandshakeEngine = InputEngine(
                injector: preHandshakeInjector,
                permissionChecker: MediaAlwaysTrustedChecker(),
                sessionSecurityChecker: UnlockedInputSecurityChecker()
            )
            await #expect(throws: InputEngineError.sessionInactive) {
                try await preHandshakeEngine.handleInput(.systemAction(action), sessionPhase: .awaitingHandshake)
            }
            #expect(preHandshakeInjector.recordedActions().isEmpty)
        }
    }

    @Test("Focused window surface rejects media actions when target app is not frontmost")
    func focusedWindowRejectsMediaActionWhenNotFrontmost() async throws {
        let injector = MediaKeyRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MediaAlwaysTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: MediaWindowChecker(validation: .notFrontmost)
        )
        let sessionID = UUID()
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        await engine.activateSession(sessionID, inputEnabled: true)

        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        let geometry = try WindowInputGeometry(
            identity: WindowIdentity(windowID: 42, ownerPID: 99, catalogRevision: 1),
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
            videoSize: ViewportPixels(width: 800, height: 600)
        )
        #expect(await engine.commitSurface(.window(geometry), token: token))
        let surfaceAction = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .systemAction(.mediaPlayPause)
        )
        await #expect(throws: InputEngineError.focusedApplicationNotFrontmost) {
            try await engine.handleSurfaceInput(surfaceAction, sessionID: sessionID, sessionPhase: activePhase)
        }
        #expect(injector.recordedActions().isEmpty)
    }
}

private struct MediaWindowChecker: LiveWindowGeometryChecking {
    let validation: WindowInputValidation

    func validateWindow(_: WindowInputGeometry, target _: WindowValidationTarget) -> WindowInputValidation {
        validation
    }

    func currentPointerLocation() -> GlobalPointerPoint? {
        nil
    }
}

private struct MediaAlwaysTrustedChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private struct MediaNeverTrustedChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        false
    }
}

private final class MediaKeyRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }
}
