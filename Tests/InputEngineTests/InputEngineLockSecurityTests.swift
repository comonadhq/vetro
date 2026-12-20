import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing

@Suite("InputEngine Lock Screen, Secure Event Input, and Gate Laws")
struct InputEngineLockSecurityTests {
    private static let sampleEvents: [InputEvent] = [
        .key(scancode: 0, isDown: true, modifiers: []),
        .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
        .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
        .scroll(deltaX: 0, deltaY: -4, isPrecise: true),
        .dictatedText("secret-password"),
        .systemAction(.spotlight),
        .contentZoom(phase: .changed, magnificationDelta: 0.2)
    ]

    @Test(
        "Lock and Secure Event Input block input and release holds [control:input-engine-lock-secure-input]"
    )
    func screenLockAndSecureEventInputBlockRegularInputAndReleaseHeldInputs() async throws {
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

        rig.security.setLocked(false)
        try await rig.engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.25),
            sessionID: rig.sessionID,
            sessionPhase: rig.phase
        )
        rig.security.setSecureInput(true)
        rig.injector.clear()
        let blockedSurface = try SurfaceInput(surfaceRevision: rig.token.revision, event: .dictatedText("blocked"))
        await #expect(throws: InputEngineError.secureEventInputActive) {
            try await rig.engine.handleSurfaceInput(blockedSurface, sessionID: rig.sessionID, sessionPhase: rig.phase)
        }
        #expect(await rig.engine.hasHeldInputs == false)
        #expect(await rig.engine.lastReleaseReason == .secureEventInputActive)
        #expect(rig.injector.recordedActions() == [.mouseButton(button: .left, isDown: false, x: 250, y: 250)])
        try await assertAllEventsRejected(on: rig, expected: .secureEventInputActive)

        rig.security.setSecureInput(false)
        try await rig.engine.handleInput(
            .pointerMove(normalizedX: 0.5, normalizedY: 0.75),
            sessionID: rig.sessionID,
            sessionPhase: rig.phase
        )
        #expect(rig.injector.recordedActions() == [.mouseMove(x: 500, y: 750)])
    }

    @Test(
        "Result gate composition preserves identity, associativity, and effects [control:input-engine-gate-laws]"
    )
    func inputGateCompositionPreservesMonadLaws() async throws {
        let unlockedMove = try SurfaceInput(
            surfaceRevision: 1,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        )
        let scenarios: [GateLawScenario] = [
            GateLawScenario(locked: false, secureInput: false, expected: .success(1)),
            GateLawScenario(locked: true, secureInput: false, expected: .failure(.screenLocked)),
            GateLawScenario(locked: false, secureInput: true, expected: .failure(.secureEventInputActive))
        ]
        for scenario in scenarios {
            let leftDirect = try await evaluateSurfaceStep(unlockedMove, scenario: scenario)
            let leftViaReturn = try await bindAsyncResult(
                .success(unlockedMove),
                { try await evaluateSurfaceStep($0, scenario: scenario) }
            )
            #expect(leftDirect.result == scenario.expected)
            #expect(leftViaReturn == leftDirect)

            let rightViaReturn = try await bindAsyncResult(
                leftDirect.result,
                { Result<Int, InputEngineError>.success($0) }
            )
            #expect(rightViaReturn == leftDirect.result)

            let stepF: (SurfaceInput) async throws -> Result<SurfaceInput, InputEngineError> = { input in
                scenario.locked ? .failure(.screenLocked) : .success(input)
            }
            let stepG: (SurfaceInput) async throws -> Result<SurfaceInput, InputEngineError> = { input in
                scenario.secureInput ? .failure(.secureEventInputActive) : .success(input)
            }
            let leftAssoc = try await bindAsyncResult(
                bindAsyncResult(stepF(unlockedMove), stepG),
                { try await evaluateSurfaceStep($0, scenario: scenario).result }
            )
            let rightAssoc = try await bindAsyncResult(
                stepF(unlockedMove),
                { value in
                    try await bindAsyncResult(
                        stepG(value),
                        { try await evaluateSurfaceStep($0, scenario: scenario).result }
                    )
                }
            )
            #expect(leftAssoc == rightAssoc)
            #expect(leftAssoc == leftDirect.result)
        }
    }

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

    private func evaluateSurfaceStep(
        _ input: SurfaceInput,
        scenario: GateLawScenario
    ) async throws -> SurfaceStepObservation {
        let rig = try await makeReadyEngineRig()
        rig.security.setLocked(scenario.locked)
        rig.security.setSecureInput(scenario.secureInput)
        let surfaceInput = try SurfaceInput(surfaceRevision: rig.token.revision, event: input.event)
        do {
            try await rig.engine.handleSurfaceInput(surfaceInput, sessionID: rig.sessionID, sessionPhase: rig.phase)
            let count = await rig.engine.injectedActionCount
            return SurfaceStepObservation(result: .success(count), actions: rig.injector.recordedActions())
        } catch {
            return SurfaceStepObservation(result: .failure(error), actions: rig.injector.recordedActions())
        }
    }

    private func bindAsyncResult<A, B>(
        _ input: Result<A, InputEngineError>,
        _ transform: (A) async throws -> Result<B, InputEngineError>
    ) async throws -> Result<B, InputEngineError> {
        switch input {
        case let .success(value):
            try await transform(value)
        case let .failure(error):
            .failure(error)
        }
    }

    private func bindAsyncResult<A>(
        _ input: Result<A, InputEngineError>,
        _ transform: (A) async throws -> SurfaceStepObservation
    ) async throws -> SurfaceStepObservation {
        switch input {
        case let .success(value):
            try await transform(value)
        case let .failure(error):
            SurfaceStepObservation(result: .failure(error), actions: [])
        }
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

private struct GateLawScenario {
    let locked: Bool
    let secureInput: Bool
    let expected: Result<Int, InputEngineError>
}

private struct SurfaceStepObservation: Equatable {
    let result: Result<Int, InputEngineError>
    let actions: [InjectedHIDAction]
}

struct UnlockedInputSecurityChecker: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool { false }
    func isSecureEventInputEnabled() -> Bool { false }
}

private struct LockTestAccessibilityChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool { true }
}

private final class LockTestHIDInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }

    func clear() {
        actions.withLock { $0.removeAll() }
    }
}

private final class MutableInputSecurityChecker: InputSessionSecurityChecking, @unchecked Sendable {
    private let state: Mutex<(locked: Bool, secureInput: Bool)>

    init(locked: Bool, secureInput: Bool) {
        state = Mutex((locked: locked, secureInput: secureInput))
    }

    func setLocked(_ locked: Bool) { state.withLock { $0.locked = locked } }
    func setSecureInput(_ secureInput: Bool) { state.withLock { $0.secureInput = secureInput } }
    func isScreenLocked() -> Bool { state.withLock { $0.locked } }
    func isSecureEventInputEnabled() -> Bool { state.withLock { $0.secureInput } }
}
