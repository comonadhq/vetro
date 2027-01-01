import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
#if os(macOS)
    import CoreGraphics
#endif

@Suite("InputEngine Lock Screen and Secure Event Input")
struct InputEngineLockSecurityTests {
    private static let sampleEvents: [InputEvent] = [
        .key(scancode: 0, isDown: true, modifiers: []),
        .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
        .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
        .scroll(deltaX: 0, deltaY: -4, isPrecise: true),
        .dictatedText("secret-password"),
        .typedText("secret-password"),
        .systemAction(.spotlight),
        .contentZoom(phase: .changed, magnificationDelta: 0.2)
    ]

    @Test("Screen lock blocks manual input and releases held keys")
    func screenLockBlocksManualInput() async throws {
        let rig = try await makeReadyEngineRig()
        try await rig.engine.handleInput(
            .key(scancode: 6, isDown: true, modifiers: [.shift]),
            sessionID: rig.sessionID,
            sessionPhase: rig.phase
        )
        #expect(await rig.engine.hasHeldInputs)

        rig.security.setLocked(true)
        rig.injector.clear()
        await #expect(throws: InputEngineError.screenLocked) {
            try await rig.engine.handleInput(Self.sampleEvents[0], sessionID: rig.sessionID, sessionPhase: rig.phase)
        }
        #expect(await rig.engine.hasHeldInputs == false)
        #expect(await rig.engine.lastReleaseReason == .screenLocked)
        #expect(rig.injector.recordedActions() == [
            .key(scancode: 6, isDown: false, modifiers: []),
            .modifierFlags([])
        ])
        try await assertAllEventsRejected(on: rig, expected: .screenLocked)
    }

    @Test("Secure Input refuses spoken words, and typed text still passes [control:input-dictation-secure]")
    func secureInputRefusesSpokenWords() async throws {
        let rig = try await makeReadyEngineRig()
        func send(_ event: InputEvent) async throws {
            let input = try SurfaceInput(surfaceRevision: rig.token.revision, event: event)
            try await rig.engine.handleSurfaceInput(input, sessionID: rig.sessionID, sessionPhase: rig.phase)
        }
        try await send(.dictatedText("hello"))
        rig.security.setSecureInput(true)
        rig.injector.clear()
        await #expect(throws: InputEngineError.secureEventInputActive) {
            try await send(.dictatedText("a secret"))
        }
        #expect(rig.injector.recordedActions().isEmpty)
        try await send(.typedText("a secret"))
        #expect(rig.injector.recordedActions() == [.unicodeText("a secret")])
    }

    @Test("Secure Input allows manual input while blocking automated actions [control:input-gate-split]")
    func secureInputAllowsManualAndBlocksAutomated() async throws {
        let rig = try await makeReadyEngineRig()
        rig.security.setSecureInput(true)
        rig.injector.clear()

        let manualTyped = try SurfaceInput(surfaceRevision: rig.token.revision, event: .typedText("P@ss123"))
        try await rig.engine.handleSurfaceInput(manualTyped, sessionID: rig.sessionID, sessionPhase: rig.phase)
        try await rig.engine.handleInput(
            .key(scancode: 0x00, isDown: true, modifiers: []),
            sessionID: rig.sessionID,
            sessionPhase: rig.phase
        )
        try await rig.engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.25),
            sessionID: rig.sessionID,
            sessionPhase: rig.phase
        )
        #expect(rig.injector.recordedActions() == [
            .unicodeText("P@ss123"),
            .key(scancode: 0x00, isDown: true, modifiers: []),
            .mouseButton(button: .left, isDown: true, x: 250, y: 250)
        ])
        #expect(rig.injector.recordedSecureFlags() == [true, true, true])

        await #expect(throws: InputEngineError.secureEventInputActive) {
            _ = try await rig.engine.performWhenInputAllowed(
                surfaceRevision: rig.token.revision,
                sessionID: rig.sessionID,
                sessionPhase: rig.phase,
                unless: { nil },
                { true }
            )
        }
        let shortcut = ShortcutKeyStroke(scancode: 0x00, modifiers: [.command])
        await #expect(throws: InputEngineError.secureEventInputActive) {
            _ = try await rig.engine.sendCompanionShortcut(
                shortcut,
                surfaceRevision: rig.token.revision,
                sessionID: rig.sessionID,
                sessionPhase: rig.phase,
                while: { true }
            )
        }
        await rig.engine.endSession(rig.sessionID, reason: .disconnect)
        let localOutcome = await rig.engine.performLocalAction(
            in: "com.example.app",
            while: { true },
            unless: { nil },
            { .done }
        )
        #expect(localOutcome == .blocked(.passwordField))
    }

    #if os(macOS)
        @Test("Unicode CGEvents isolate state and split scalars [control:input-engine-isolated-unicode]")
        func unicodeEventsUseIsolatedPrivateStateAndZeroedFlags() throws {
            let text = "Pass!🚀123"
            let pairs = try CGEventInjector.makeIsolatedUnicodeEvents(for: text)
            #expect(pairs.isEmpty == false)
            #expect(try decodePairs(pairs) == text)

            let singlePairs = try CGEventInjector.makeIsolatedSingleScalarUnicodeEvents(for: text)
            #expect(singlePairs.count == text.unicodeScalars.count)
            #expect(try decodePairs(singlePairs) == text)
        }

        private func decodePairs(_ pairs: [(keyDown: CGEvent, keyUp: CGEvent)]) throws -> String {
            var decodedUnits: [UniChar] = []
            for pair in pairs {
                for event in [pair.keyDown, pair.keyUp] {
                    let source = try #require(CGEventSource(event: event))
                    #expect(source.sourceStateID != .hidSystemState)
                    #expect(source.sourceStateID != .combinedSessionState)
                    #expect(event.flags.isEmpty)
                    #expect(event.flags.rawValue == 0)
                }
                var actualLength = 0
                var buffer = [UniChar](repeating: 0, count: 20)
                pair.keyDown.keyboardGetUnicodeString(
                    maxStringLength: buffer.count,
                    actualStringLength: &actualLength,
                    unicodeString: &buffer
                )
                decodedUnits.append(contentsOf: buffer.prefix(actualLength))
            }
            return String(decoding: decodedUnits, as: UTF16.self)
        }
    #endif

    private func makeReadyEngineRig() async throws -> LockSecurityEngineRig {
        let injector = LockTestHIDInjector()
        let checker = LockTestAccessibilityChecker()
        let security = MutableInputSecurityChecker(locked: false, secureInput: false)
        let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
        let engine = InputEngine(
            injector: injector,
            permissionChecker: checker,
            sessionSecurityChecker: security,
            displayBounds: bounds
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        await engine.activateSession(sessionID, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        #expect(await engine.commitSurface(.display(surface: token, id: 1, bounds: bounds), token: token))
        return LockSecurityEngineRig(
            engine: engine,
            injector: injector,
            security: security,
            sessionID: sessionID,
            token: token,
            phase: phase
        )
    }

    private func assertAllEventsRejected(
        on rig: LockSecurityEngineRig,
        expected: InputEngineError
    ) async throws {
        rig.injector.clear()
        let releaseCount = await rig.engine.releaseInvocationCount
        for event in Self.sampleEvents {
            await #expect(throws: expected) {
                try await rig.engine.handleInput(event, sessionID: rig.sessionID, sessionPhase: rig.phase)
            }
            let surfaceInput = try SurfaceInput(surfaceRevision: rig.token.revision, event: event)
            await #expect(throws: expected) {
                try await rig.engine.handleSurfaceInput(surfaceInput, sessionID: rig.sessionID, sessionPhase: rig.phase)
            }
        }
        #expect(rig.injector.recordedActions().isEmpty)
        #expect(await rig.engine.releaseInvocationCount == releaseCount)
    }
}

private struct LockSecurityEngineRig {
    let engine: InputEngine
    let injector: LockTestHIDInjector
    let security: MutableInputSecurityChecker
    let sessionID: UUID
    let token: SurfaceToken
    let phase: SessionPhase
}

struct UnlockedInputSecurityChecker: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool { false }
    func isSecureEventInputEnabled() -> Bool { false }
}

private struct LockTestAccessibilityChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool { true }
}

private final class LockTestHIDInjector: HIDEventInjector, Sendable {
    private let entries = Mutex<[(action: InjectedHIDAction, secure: Bool)]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        inject(action, secureInputActive: false)
    }

    func inject(_ action: InjectedHIDAction, secureInputActive: Bool) {
        entries.withLock { $0.append((action, secureInputActive)) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        entries.withLock { $0.map(\.action) }
    }

    func recordedSecureFlags() -> [Bool] {
        entries.withLock { $0.map(\.secure) }
    }

    func clear() {
        entries.withLock { $0.removeAll() }
    }
}

private final class MutableInputSecurityChecker: InputSessionSecurityChecking, Sendable {
    private let state: Mutex<(locked: Bool, secureInput: Bool)>

    init(locked: Bool, secureInput: Bool) {
        state = Mutex((locked: locked, secureInput: secureInput))
    }

    func setLocked(_ locked: Bool) { state.withLock { $0.locked = locked } }
    func setSecureInput(_ secureInput: Bool) { state.withLock { $0.secureInput = secureInput } }
    func isScreenLocked() -> Bool { state.withLock { $0.locked } }
    func isSecureEventInputEnabled() -> Bool { state.withLock { $0.secureInput } }
}
