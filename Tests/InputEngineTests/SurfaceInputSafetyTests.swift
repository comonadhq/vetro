import CoreProtocol
import Foundation
import Testing
@testable import InputEngine

private final class SurfaceRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [InjectedHIDAction] = []
    private var failNextKeyUpCount = 0

    func failNextKeyUps(_ count: Int) {
        lock.lock()
        failNextKeyUpCount = count
        lock.unlock()
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        lock.lock()
        defer { lock.unlock() }
        if case .key(_, isDown: false, _) = action, failNextKeyUpCount > 0 {
            failNextKeyUpCount -= 1
            throw .eventCreationFailed("injected release error")
        }
        actions.append(action)
    }

    func recordedActions() -> [InjectedHIDAction] {
        lock.lock()
        defer { lock.unlock() }
        return actions
    }
}

private final class MutableAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var trusted: Bool

    init(trusted: Bool = true) {
        self.trusted = trusted
    }

    func setTrusted(_ value: Bool) {
        lock.lock()
        trusted = value
        lock.unlock()
    }

    func isAccessibilityTrusted() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return trusted
    }
}

private final class ScriptedWindowGeometryChecker: LiveWindowGeometryChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var nextValidation: WindowInputValidation = .valid
    private var validationByTarget: ((WindowValidationTarget) -> WindowInputValidation)?
    private var pointerLocation: GlobalPointerPoint? = GlobalPointerPoint(x: 500, y: 514)
    private(set) var checkedTargets: [WindowValidationTarget] = []

    func setValidation(_ validation: WindowInputValidation) {
        lock.lock()
        nextValidation = validation
        validationByTarget = nil
        lock.unlock()
    }

    func setValidationHandler(_ handler: @escaping @Sendable (WindowValidationTarget) -> WindowInputValidation) {
        lock.lock()
        validationByTarget = handler
        lock.unlock()
    }

    func setCurrentPointerLocation(_ point: GlobalPointerPoint?) {
        lock.lock()
        pointerLocation = point
        lock.unlock()
    }

    func currentPointerLocation() -> GlobalPointerPoint? {
        lock.lock()
        defer { lock.unlock() }
        return pointerLocation
    }

    func validateWindow(_: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation {
        lock.lock()
        defer { lock.unlock() }
        checkedTargets.append(target)
        if let validationByTarget {
            return validationByTarget(target)
        }
        return nextValidation
    }
}

@Suite("InputEngine SurfaceToken Authority, Window Mapping, and Release Safety")
struct SurfaceInputSafetyTests {
    @Test("beginSurfaceChange closes gate and releases held inputs [control:vd-surface-release]")
    func beginSurfaceChangeReleasesHeldInputsAndBlocksStaleCommit() async throws {
        let injector = SurfaceRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MutableAccessibilityChecker(trusted: true),
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        await engine.activateSession(sessionID, inputEnabled: true)
        let token1 = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        #expect(await engine.commitSurface(
            .display(surface: token1, id: 1, bounds: DisplayBounds(originX: 0, originY: 0, width: 1000, height: 500)),
            token: token1
        ))

        try await engine.handleSurfaceInput(
            SurfaceInput(surfaceRevision: token1.revision, event: .key(scancode: 4, isDown: true, modifiers: [.shift])),
            sessionID: sessionID,
            sessionPhase: phase
        )
        try await engine.handleSurfaceInput(
            SurfaceInput(
                surfaceRevision: token1.revision,
                event: .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
            ),
            sessionID: sessionID,
            sessionPhase: phase
        )
        #expect(await engine.hasHeldInputs)

        let token2 = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        #expect(token2.revision == token1.revision + 1)
        #expect(await engine.hasHeldInputs == false)
        #expect(await engine.lastReleaseReason == .surfaceChanged)
        #expect(await engine.hasReadySurface == false)

        #expect(await engine.commitSurface(
            .display(surface: token1, id: 1, bounds: .defaultBounds),
            token: token1
        ) == false)

        await #expect(throws: InputEngineError.surfaceUnavailable) {
            try await engine.handleSurfaceInput(
                SurfaceInput(surfaceRevision: token2.revision, event: .pointerMove(normalizedX: 0.2, normalizedY: 0.2)),
                sessionID: sessionID,
                sessionPhase: phase
            )
        }
    }

    @Test("Stale tokens, padded clicks, and occlusion fail closed [control:vd-input-gate]")
    func staleTokensPaddingOcclusionAndMovedWindowFailClosed() async throws {
        let injector = SurfaceRecordingInjector()
        let checker = ScriptedWindowGeometryChecker()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MutableAccessibilityChecker(trusted: true),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: checker
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: nil)
        await engine.activateSession(sessionID, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        let geometry = try Self.makeWindowGeometry(token: token)
        #expect(await engine.commitSurface(.window(geometry), token: token))

        let moveInput = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        )
        let staleInput = try SurfaceInput(
            surfaceRevision: token.revision + 1,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        )
        let paddedInput = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .pointerMove(normalizedX: 0.02, normalizedY: 0.5)
        )
        let clickDown = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        )

        await #expect(throws: InputEngineError.staleSurfaceToken) {
            try await engine.handleSurfaceInput(staleInput, sessionID: sessionID, sessionPhase: phase)
        }
        await #expect(throws: InputEngineError.pointerOutsideSurface) {
            try await engine.handleSurfaceInput(paddedInput, sessionID: sessionID, sessionPhase: phase)
        }
        try await engine.handleSurfaceInput(clickDown, sessionID: sessionID, sessionPhase: phase)
        #expect(injector.recordedActions().last == .mouseButton(button: .left, isDown: true, x: 500, y: 514))

        checker.setValidation(.occluded)
        let scroll = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .scroll(deltaX: 0, deltaY: -10, isPrecise: true)
        )
        await #expect(throws: InputEngineError.surfaceOccluded) {
            try await engine.handleSurfaceInput(scroll, sessionID: sessionID, sessionPhase: phase)
        }
        #expect(await [engine.takeUntoldLift(), engine.takeUntoldLift(), engine.hasHeldInputs] == [true, false, false])

        checker.setValidation(.notFrontmost)
        let keyDown = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .key(scancode: 0, isDown: true, modifiers: [])
        )
        await #expect(throws: InputEngineError.focusedApplicationNotFrontmost) {
            try await engine.handleSurfaceInput(keyDown, sessionID: sessionID, sessionPhase: phase)
        }

        checker.setValidation(.geometryChanged)
        await #expect(throws: InputEngineError.surfaceGeometryChanged) {
            try await engine.handleSurfaceInput(moveInput, sessionID: sessionID, sessionPhase: phase)
        }
        #expect(await engine.currentSurfaceState == .unavailable)
    }

    private static func makeWindowGeometry(token: SurfaceToken) throws -> WindowInputGeometry {
        try WindowInputGeometry(
            identity: WindowIdentity(windowID: 88, ownerPID: 512, catalogRevision: 3),
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 200, width: 800, height: 600),
            contentInWindowPoints: SurfaceRect(x: 0, y: 28, width: 800, height: 572),
            contentInVideoPixels: SurfaceRect(x: 160, y: 0, width: 1600, height: 1144),
            videoSize: ViewportPixels(width: 1920, height: 1144)
        )
    }

    @Test("Pending releases persist and revision exhaustion retires authority [control:vd-counter-retire]")
    func pendingReleasesAndRevisionExhaustion() async throws {
        let injector = SurfaceRecordingInjector()
        let access = MutableAccessibilityChecker(trusted: true)
        let engine = InputEngine(
            injector: injector,
            permissionChecker: access,
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        await engine.activateSession(sessionID, inputEnabled: true)

        let token1 = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        #expect(await engine.commitSurface(.display(surface: token1, id: 1, bounds: .defaultBounds), token: token1))
        try await engine.handleSurfaceInput(
            SurfaceInput(surfaceRevision: token1.revision, event: .key(scancode: 6, isDown: true, modifiers: [])),
            sessionID: sessionID,
            sessionPhase: phase
        )

        injector.failNextKeyUps(1)
        let token2 = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .geometryChanged)
        #expect(await engine.hasPendingReleases)
        #expect(await engine.commitSurface(.display(surface: token2, id: 1, bounds: .defaultBounds), token: token2))

        try await engine.handleSurfaceInput(
            SurfaceInput(surfaceRevision: token2.revision, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)),
            sessionID: sessionID,
            sessionPhase: phase
        )
        #expect(await engine.hasPendingReleases == false)

        await engine.setSurfaceRevisionCounterForTesting(UInt64.max)
        await #expect(throws: InputEngineError.surfaceRevisionExhausted) {
            _ = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        }
        #expect(await engine.currentSurfaceState == .unavailable)
    }

    @Test("Releasing held drag in padding or held key after focus loss clears held inputs")
    func releasingHeldInputsAcrossPaddingOrFocusLossClearsTracker() async throws {
        let injector = SurfaceRecordingInjector()
        let checker = ScriptedWindowGeometryChecker()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MutableAccessibilityChecker(trusted: true),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: checker
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: nil)
        await engine.activateSession(sessionID, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        let geometry = try Self.makeWindowGeometry(token: token)
        #expect(await engine.commitSurface(.window(geometry), token: token))

        try await engine.handleSurfaceInput(
            SurfaceInput(
                surfaceRevision: token.revision,
                event: .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
            ),
            sessionID: sessionID,
            sessionPhase: phase
        )
        #expect(await engine.hasHeldInputs)

        await #expect(throws: InputEngineError.pointerOutsideSurface) {
            try await engine.handleSurfaceInput(
                SurfaceInput(
                    surfaceRevision: token.revision,
                    event: .pointerButton(button: .left, isDown: false, normalizedX: 0.02, normalizedY: 0.5)
                ),
                sessionID: sessionID,
                sessionPhase: phase
            )
        }
        #expect(await engine.hasHeldInputs == false)
        #expect(injector.recordedActions().last == .mouseButton(button: .left, isDown: false, x: 500, y: 514))

        try await engine.handleSurfaceInput(
            SurfaceInput(surfaceRevision: token.revision, event: .key(scancode: 4, isDown: true, modifiers: [])),
            sessionID: sessionID,
            sessionPhase: phase
        )
        #expect(await engine.hasHeldInputs)

        checker.setValidation(.notFrontmost)
        await #expect(throws: InputEngineError.focusedApplicationNotFrontmost) {
            try await engine.handleSurfaceInput(
                SurfaceInput(surfaceRevision: token.revision, event: .key(scancode: 4, isDown: false, modifiers: [])),
                sessionID: sessionID,
                sessionPhase: phase
            )
        }
        #expect(await engine.hasHeldInputs == false)
        #expect(injector.recordedActions().last == .key(scancode: 4, isDown: false, modifiers: []))
    }

    @Test("Focus Window scroll validates live system pointer and carries it onto the scroll event")
    func focusWindowScrollValidatesLiveSystemPointer() async throws {
        let injector = SurfaceRecordingInjector()
        let checker = ScriptedWindowGeometryChecker()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: MutableAccessibilityChecker(trusted: true),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: checker
        )
        let sessionID = UUID()
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: nil)
        await engine.activateSession(sessionID, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
        let geometry = try Self.makeWindowGeometry(token: token)
        #expect(await engine.commitSurface(.window(geometry), token: token))

        let move = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        )
        let scroll = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .scroll(deltaX: 3, deltaY: -12, isPrecise: true)
        )
        try await engine.handleSurfaceInput(move, sessionID: sessionID, sessionPhase: phase)

        let movedOutside = GlobalPointerPoint(x: 950, y: 750)
        checker.setCurrentPointerLocation(movedOutside)
        checker.setValidationHandler { $0 == .pointer(movedOutside) ? .occluded : .valid }
        await #expect(throws: InputEngineError.surfaceOccluded) {
            try await engine.handleSurfaceInput(scroll, sessionID: sessionID, sessionPhase: phase)
        }
        #expect(checker.checkedTargets.last == .pointer(movedOutside))

        checker.setCurrentPointerLocation(nil)
        await #expect(throws: InputEngineError.surfaceOccluded) {
            try await engine.handleSurfaceInput(scroll, sessionID: sessionID, sessionPhase: phase)
        }
        #expect(injector.recordedActions().count == 1)

        let liveInside = GlobalPointerPoint(x: 320, y: 410)
        checker.setCurrentPointerLocation(liveInside)
        checker.setValidation(.valid)
        try await engine.handleSurfaceInput(scroll, sessionID: sessionID, sessionPhase: phase)
        #expect(checker.checkedTargets.last == .pointer(liveInside))
        #expect(injector.recordedActions().last == .scroll(ScrollInjection(
            deltaX: 3,
            deltaY: -12,
            isPrecise: true,
            location: liveInside
        )))
        #if os(macOS)
            let cgEvent = try #require(
                CGEventInjector.makeScrollEvent(
                    source: nil,
                    deltaX: 3,
                    deltaY: -12,
                    isPrecise: true,
                    location: liveInside
                )
            )
            #expect(Double(cgEvent.location.x) == liveInside.x)
            #expect(Double(cgEvent.location.y) == liveInside.y)
        #endif
    }
}
