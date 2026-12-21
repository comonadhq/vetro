import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
#if os(macOS)
    import CoreGraphics
#endif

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
        let firstMove = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.25, normalizedY: 0.5))
        let secondMove = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
        let thirdMove = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.75, normalizedY: 0.25))
        let scenarios: [GateLawScenario] = [
            GateLawScenario(
                blockAtStep: nil,
                blockKind: nil,
                expectedSingle: ObservedStepResult(result: .success(1), actions: [.mouseMove(x: 250, y: 500)]),
                expectedChain: ObservedStepResult(
                    result: .success(3),
                    actions: [.mouseMove(x: 250, y: 500), .mouseMove(x: 500, y: 500), .mouseMove(x: 750, y: 250)]
                )
            ),
            GateLawScenario(
                blockAtStep: 1,
                blockKind: .screenLocked,
                expectedSingle: ObservedStepResult(result: .failure(.screenLocked), actions: []),
                expectedChain: ObservedStepResult(result: .failure(.screenLocked), actions: [])
            ),
            GateLawScenario(
                blockAtStep: 1,
                blockKind: .secureEventInputActive,
                expectedSingle: ObservedStepResult(result: .failure(.secureEventInputActive), actions: []),
                expectedChain: ObservedStepResult(result: .failure(.secureEventInputActive), actions: [])
            ),
            GateLawScenario(
                blockAtStep: 2,
                blockKind: .screenLocked,
                expectedSingle: ObservedStepResult(result: .success(1), actions: [.mouseMove(x: 250, y: 500)]),
                expectedChain: ObservedStepResult(
                    result: .failure(.screenLocked),
                    actions: [.mouseMove(x: 250, y: 500)]
                )
            )
        ]
        for scenario in scenarios {
            let direct = try await runSingleStep(firstMove, scenario: scenario)
            let leftID = try await bindObserved(unitObserved(firstMove)) {
                try await runSingleStep($0, scenario: scenario)
            }
            let rightID = try await bindObserved(direct, unitObserved)
            #expect(direct == scenario.expectedSingle)
            #expect(leftID == direct)
            #expect(rightID == direct)

            let leftAssoc = try await runLeftAssocChain(firstMove, secondMove, thirdMove, scenario: scenario)
            let rightAssoc = try await runRightAssocChain(firstMove, secondMove, thirdMove, scenario: scenario)
            #expect(leftAssoc == scenario.expectedChain)
            #expect(rightAssoc == leftAssoc)
        }
    }

    #if os(macOS)
        @Test(
            "Unicode CGEvents use isolated state and zeroed flags [control:input-engine-isolated-unicode]"
        )
        func unicodeEventsUseIsolatedPrivateStateAndZeroedFlags() throws {
            let text = "Pass!🚀123"
            let pairs = try CGEventInjector.makeIsolatedUnicodeEvents(for: text)
            #expect(pairs.isEmpty == false)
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
            #expect(String(decoding: decodedUnits, as: UTF16.self) == text)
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

    private func runSingleStep(
        _ input: SurfaceInput,
        scenario: GateLawScenario
    ) async throws -> ObservedStepResult<Int> {
        let rig = try await makeReadyEngineRig()
        return try await applySurfaceStep(input, stepNumber: 1, scenario: scenario, on: rig)
    }

    private func runLeftAssocChain(
        _ first: SurfaceInput,
        _ second: SurfaceInput,
        _ third: SurfaceInput,
        scenario: GateLawScenario
    ) async throws -> ObservedStepResult<Int> {
        let rig = try await makeReadyEngineRig()
        let firstStep = try await applySurfaceStep(first, stepNumber: 1, scenario: scenario, on: rig)
        let firstTwo = try await bindObserved(firstStep) { _ in
            try await applySurfaceStep(second, stepNumber: 2, scenario: scenario, on: rig)
        }
        return try await bindObserved(firstTwo) { _ in
            try await applySurfaceStep(third, stepNumber: 3, scenario: scenario, on: rig)
        }
    }

    private func runRightAssocChain(
        _ first: SurfaceInput,
        _ second: SurfaceInput,
        _ third: SurfaceInput,
        scenario: GateLawScenario
    ) async throws -> ObservedStepResult<Int> {
        let rig = try await makeReadyEngineRig()
        let firstStep = try await applySurfaceStep(first, stepNumber: 1, scenario: scenario, on: rig)
        return try await bindObserved(firstStep) { _ in
            let secondStep = try await applySurfaceStep(second, stepNumber: 2, scenario: scenario, on: rig)
            return try await bindObserved(secondStep) { _ in
                try await applySurfaceStep(third, stepNumber: 3, scenario: scenario, on: rig)
            }
        }
    }

    private func applySurfaceStep(
        _ input: SurfaceInput,
        stepNumber: Int,
        scenario: GateLawScenario,
        on rig: LockSecurityEngineRig
    ) async throws -> ObservedStepResult<Int> {
        if scenario.blockAtStep == stepNumber {
            rig.security.setLocked(scenario.blockKind == .screenLocked)
            rig.security.setSecureInput(scenario.blockKind == .secureEventInputActive)
        }
        let beforeCount = rig.injector.recordedActions().count
        let surfaceInput = try SurfaceInput(surfaceRevision: rig.token.revision, event: input.event)
        do {
            try await rig.engine.handleSurfaceInput(surfaceInput, sessionID: rig.sessionID, sessionPhase: rig.phase)
            let count = await rig.engine.injectedActionCount
            let delta = Array(rig.injector.recordedActions().dropFirst(beforeCount))
            return ObservedStepResult(result: .success(count), actions: delta)
        } catch {
            let delta = Array(rig.injector.recordedActions().dropFirst(beforeCount))
            return ObservedStepResult(result: .failure(error), actions: delta)
        }
    }

    private func unitObserved<A: Equatable>(_ value: A) -> ObservedStepResult<A> {
        ObservedStepResult(result: .success(value), actions: [])
    }

    private func bindObserved<A: Equatable, B: Equatable>(
        _ input: ObservedStepResult<A>,
        _ transform: (A) async throws -> ObservedStepResult<B>
    ) async throws -> ObservedStepResult<B> {
        switch input.result {
        case let .success(value):
            let next = try await transform(value)
            return ObservedStepResult(result: next.result, actions: input.actions + next.actions)
        case let .failure(error):
            return ObservedStepResult(result: .failure(error), actions: input.actions)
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
    let blockAtStep: Int?
    let blockKind: InputEngineError?
    let expectedSingle: ObservedStepResult<Int>
    let expectedChain: ObservedStepResult<Int>
}

private struct ObservedStepResult<Value: Equatable>: Equatable {
    let result: Result<Value, InputEngineError>
    let actions: [InjectedHIDAction]
}

struct UnlockedInputSecurityChecker: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool { false }
    func isSecureEventInputEnabled() -> Bool { false }
}

private struct LockTestAccessibilityChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool { true }
}

private final class LockTestHIDInjector: HIDEventInjector, Sendable {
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
