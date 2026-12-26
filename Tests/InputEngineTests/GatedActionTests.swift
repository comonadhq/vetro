import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import InputEngine

@Suite("Gated Action Tests")
struct GatedActionTests {
    @Test(
        "A blocked Mac runs no action [control:gated-action-blocked]",
        arguments: [
            GateCase(block: { $0.isTrusted = false }, error: .accessibilityPermissionMissing),
            GateCase(block: { $0.isLocked = true }, error: .screenLocked),
            GateCase(block: { $0.isSecureInput = true }, error: .secureEventInputActive),
            GateCase(block: { $0.window = .notFrontmost }, error: .focusedApplicationNotFrontmost),
            GateCase(block: { $0.window = .geometryChanged }, error: .surfaceGeometryChanged)
        ]
    )
    func blockedMacRunsNoAction(gate: GateCase) async throws {
        let setup = try await GateSetup()
        setup.mac.state.withLock { gate.block(&$0) }

        await #expect(throws: gate.error) { try await setup.run() }
        #expect(setup.runs.withLock { $0 } == 0)
    }

    @Test("A view-only, ended or older Session runs no action")
    func otherSessionStatesRunNoAction() async throws {
        let setup = try await GateSetup()
        await #expect(throws: InputEngineError.staleSurfaceToken) { try await setup.run(revision: setup.revision + 1) }
        await #expect(throws: InputEngineError.sessionInactive) { try await setup.run(sessionID: UUID()) }

        await setup.engine.setInputEnabled(false, releaseReason: .viewOnlyEnabled)
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) { try await setup.run() }

        await setup.engine.endSession(reason: .disconnect)
        await #expect(throws: InputEngineError.sessionInactive) { try await setup.run() }
        #expect(setup.runs.withLock { $0 } == 0)
    }

    @Test("A password field that opens during the last look stops the action")
    func passwordFieldDuringTheLastLook() async throws {
        let setup = try await GateSetup()
        await #expect(throws: InputEngineError.secureEventInputActive) {
            try await setup.run {
                setup.mac.state.withLock { $0.isSecureInput = true }
                return nil
            }
        }
        #expect(setup.runs.withLock { $0 } == 0)
    }

    @Test(
        "The phone learns the end of a press, and not the end of a scroll [control:gated-action-told]",
        arguments: [
            (InputEvent.key(scancode: 0xE2, isDown: true, modifiers: [.option]), true),
            (.scroll(deltaX: 0, deltaY: 4, isPrecise: true, phase: .active(.began)), false)
        ]
    )
    func onlyAPressIsTold(input: InputEvent, isTold: Bool) async throws {
        let setup = try await GateSetup()
        setup.mac.state.withLock { $0.pointer = GlobalPointerPoint(x: 10, y: 10) }
        try await setup.send(input)
        #expect(await setup.engine.hasHeldInputs)
        _ = try await setup.run()
        #expect(await !setup.engine.hasHeldInputs)
        #expect(await setup.engine.takeUntoldLift() == isTold)
        #expect(await !setup.engine.takeUntoldLift())
    }

    @Test("Held keys go up before the action, and a key that stays down stops it [control:gated-action-release]")
    func heldKeysGoUpFirst() async throws {
        let setup = try await GateSetup()
        try await setup.holdOption()
        setup.mac.state.withLock { $0.failsRelease = true }

        await #expect(throws: InputEngineError.eventCreationFailed("release")) { try await setup.run() }
        #expect(setup.runs.withLock { $0 } == 0)

        setup.mac.state.withLock { $0.failsRelease = false }
        #expect(try await setup.run() == .modifierFlags([]))
        #expect(setup.runs.withLock { $0 } == 1)
    }
}

struct GateCase: Sendable {
    let block: @Sendable (inout FakeMac.State) -> Void
    let error: InputEngineError
}

final class FakeMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking,
    LiveWindowGeometryChecking {
    struct State {
        var isTrusted = true
        var isLocked = false
        var isSecureInput = false
        var window = WindowInputValidation.valid
        var pointer: GlobalPointerPoint?
        var failsRelease = false
        var lastAction: InjectedHIDAction?
    }

    let state = Mutex(State())

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let fails = state.withLock {
            if case .key(_, isDown: false, _) = action, $0.failsRelease {
                return true
            }
            $0.lastAction = action
            return false
        }
        if fails {
            throw .eventCreationFailed("release")
        }
    }

    func isAccessibilityTrusted() -> Bool {
        state.withLock { $0.isTrusted }
    }

    func isScreenLocked() -> Bool {
        state.withLock { $0.isLocked }
    }

    func isSecureEventInputEnabled() -> Bool {
        state.withLock { $0.isSecureInput }
    }

    func currentPointerLocation() -> GlobalPointerPoint? {
        state.withLock { $0.pointer }
    }

    func validateWindow(_: WindowInputGeometry, target _: WindowValidationTarget) -> WindowInputValidation {
        state.withLock { $0.window }
    }
}

private final class GateSetup: Sendable {
    let mac = FakeMac()
    let runs = Mutex(0)
    let engine: InputEngine
    let sessionID = UUID()
    let revision: UInt64
    private let phase = SessionPhase.active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)

    init() async throws {
        engine = InputEngine(
            injector: mac,
            permissionChecker: mac,
            sessionSecurityChecker: mac,
            liveWindowChecker: mac
        )
        await engine.activateSession(sessionID, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        revision = token.revision
        let window = try WindowInputGeometry(
            identity: WindowIdentity(windowID: 7, ownerPID: 42, catalogRevision: 1),
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1600, height: 1200),
            videoSize: ViewportPixels(width: 1600, height: 1200)
        )
        #expect(await engine.commitSurface(.window(window), token: token))
    }

    func run(
        revision: UInt64? = nil,
        sessionID: UUID? = nil,
        lastLook: @escaping @Sendable () -> InjectedHIDAction?? = { nil }
    ) async throws -> InjectedHIDAction? {
        try await engine.performWhenInputAllowed(
            surfaceRevision: revision ?? self.revision,
            sessionID: sessionID ?? self.sessionID,
            sessionPhase: phase,
            unless: lastLook
        ) {
            self.runs.withLock { $0 += 1 }
            return self.mac.state.withLock { $0.lastAction }
        }
    }

    func holdOption() async throws {
        try await send(.key(scancode: 0xE2, isDown: true, modifiers: [.option]))
    }

    func send(_ event: InputEvent) async throws {
        try await engine.handleSurfaceInput(
            SurfaceInput(surfaceRevision: revision, event: event),
            sessionID: sessionID,
            sessionPhase: phase
        )
    }
}
