import AppKit
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing

@Suite("Host Scroll Phases and Content Zoom Injection")
struct ScrollAndZoomInputTests {
    @Test("CGEventInjector sets public scroll and momentum phase fields [control:host-scroll-phase-fields]")
    func scrollEventSetsPublicPhaseFields() throws {
        let activeCases = [
            ActivePhaseExpectation(phase: .began, cgPhase: .began, nsPhase: .began),
            ActivePhaseExpectation(phase: .changed, cgPhase: .changed, nsPhase: .changed),
            ActivePhaseExpectation(phase: .ended, cgPhase: .ended, nsPhase: .ended),
            ActivePhaseExpectation(phase: .cancelled, cgPhase: .cancelled, nsPhase: .cancelled),
            ActivePhaseExpectation(phase: .mayBegin, cgPhase: .mayBegin, nsPhase: .mayBegin)
        ]
        for item in activeCases {
            let event = try #require(
                CGEventInjector.makeScrollEvent(
                    source: nil,
                    deltaX: 2,
                    deltaY: -12,
                    isPrecise: true,
                    location: nil,
                    phase: .active(item.phase)
                )
            )
            #expect(event.getIntegerValueField(.scrollWheelEventScrollPhase) == Int64(item.cgPhase.rawValue))
            #expect(event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0)
            let nsEvent = try #require(NSEvent(cgEvent: event))
            #expect(nsEvent.phase == item.nsPhase)
            #expect(nsEvent.momentumPhase.isEmpty)
        }

        let momentumCases = [
            MomentumPhaseExpectation(phase: .began, cgPhase: .begin, nsPhase: .began),
            MomentumPhaseExpectation(phase: .changed, cgPhase: .continuous, nsPhase: .changed),
            MomentumPhaseExpectation(phase: .ended, cgPhase: .end, nsPhase: .ended)
        ]
        for item in momentumCases {
            let event = try #require(
                CGEventInjector.makeScrollEvent(
                    source: nil,
                    deltaX: 0,
                    deltaY: -6,
                    isPrecise: true,
                    location: nil,
                    phase: .momentum(item.phase)
                )
            )
            #expect(event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0)
            #expect(event.getIntegerValueField(.scrollWheelEventMomentumPhase) == Int64(item.cgPhase.rawValue))
            let nsEvent = try #require(NSEvent(cgEvent: event))
            #expect(nsEvent.phase.isEmpty)
            #expect(nsEvent.momentumPhase == item.nsPhase)
        }
    }

    @Test("InputEngine forwards scroll phases and defaults none phase to zero fields")
    func scrollPhaseForwardsThroughInputEngine() async throws {
        let plain = try #require(
            CGEventInjector.makeScrollEvent(
                source: nil,
                deltaX: 0,
                deltaY: -3,
                isPrecise: true,
                location: nil,
                phase: .none
            )
        )
        #expect(plain.getIntegerValueField(.scrollWheelEventScrollPhase) == 0)
        #expect(plain.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0)

        let injector = ZoomRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        try await engine.handleInput(
            .scroll(deltaX: 1, deltaY: -8, isPrecise: true, phase: .momentum(.changed)),
            sessionPhase: activePhase
        )
        #expect(injector.recordedActions() == [
            .scroll(ScrollInjection(deltaX: 1, deltaY: -8, isPrecise: true, phase: .momentum(.changed)))
        ])
    }

    @Test("Content zoom posts Command-Plus/Minus by default and respects the gate [control:host-content-zoom-gate]")
    func contentZoomInjectsKeyStepsByDefault() async throws {
        let injector = ZoomRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(.contentZoom(phase: .began, magnificationDelta: 0), sessionPhase: activePhase)
        try await engine.handleInput(.contentZoom(phase: .changed, magnificationDelta: 0.06), sessionPhase: activePhase)
        #expect(injector.recordedActions().isEmpty)

        try await engine.handleInput(.contentZoom(phase: .changed, magnificationDelta: 0.08), sessionPhase: activePhase)
        try await engine.handleInput(.contentZoom(phase: .ended, magnificationDelta: 0), sessionPhase: activePhase)
        try await engine.handleInput(.contentZoom(phase: .began, magnificationDelta: 0), sessionPhase: activePhase)
        try await engine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: -0.15),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .contentZoom(phase: .cancelled, magnificationDelta: -0.2),
            sessionPhase: activePhase
        )

        #expect(injector.recordedActions() == [
            .key(scancode: 0x18, isDown: true, modifiers: [.command]),
            .key(scancode: 0x18, isDown: false, modifiers: [.command]),
            .modifierFlags([]),
            .key(scancode: 0x1B, isDown: true, modifiers: [.command]),
            .key(scancode: 0x1B, isDown: false, modifiers: [.command]),
            .modifierFlags([])
        ])
        #expect(await engine.magnifyFallbackCount == 0)
    }

    @Test("Extreme finite magnification deltas cap at four steps without trapping")
    func contentZoomCapsExtremeFiniteDeltasWithoutTrapping() async throws {
        let injector = ZoomRecordingInjector()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker()
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: .greatestFiniteMagnitude),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: -.greatestFiniteMagnitude),
            sessionPhase: activePhase
        )

        var tracker = HeldInputTracker()
        let maxDoubleSteps = tracker.translateContentZoomKeySteps(
            phase: .changed,
            magnificationDelta: .greatestFiniteMagnitude
        )
        let afterCap = tracker.translateContentZoomKeySteps(phase: .changed, magnificationDelta: 0.05)

        let fourZoomIn = Array(repeating: [
            InjectedHIDAction.key(scancode: 0x18, isDown: true, modifiers: [.command]),
            InjectedHIDAction.key(scancode: 0x18, isDown: false, modifiers: [.command])
        ], count: 4).flatMap(\.self) + [.modifierFlags([])]
        let fourZoomOut = Array(repeating: [
            InjectedHIDAction.key(scancode: 0x1B, isDown: true, modifiers: [.command]),
            InjectedHIDAction.key(scancode: 0x1B, isDown: false, modifiers: [.command])
        ], count: 4).flatMap(\.self) + [.modifierFlags([])]

        #expect(injector.recordedActions() == fourZoomIn + fourZoomOut)
        #expect(maxDoubleSteps == fourZoomIn)
        #expect(afterCap.isEmpty)
    }

    @Test("Native magnify flag injects magnify actions and counts fallback on failure")
    func nativeMagnifyFlagAndFallbackCount() async throws {
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        let nativeInjector = ZoomRecordingInjector()
        let nativeEngine = InputEngine(
            injector: nativeInjector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            enableNativeMagnifyEvents: true
        )
        try await nativeEngine.handleInput(
            .contentZoom(phase: .began, magnificationDelta: 0),
            sessionPhase: activePhase
        )
        try await nativeEngine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: 0.2),
            sessionPhase: activePhase
        )
        #expect(nativeInjector.recordedActions() == [
            .magnify(phase: .began, magnificationDelta: 0),
            .magnify(phase: .changed, magnificationDelta: Double(Float(0.2)))
        ])
        #expect(await nativeEngine.magnifyFallbackCount == 0)

        let failingInjector = ZoomRecordingInjector(failMagnify: true)
        let fallbackEngine = InputEngine(
            injector: failingInjector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            enableNativeMagnifyEvents: true
        )
        try await fallbackEngine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: 0.16),
            sessionPhase: activePhase
        )
        #expect(await fallbackEngine.magnifyFallbackCount == 1)
        #expect(await fallbackEngine.lastMagnifyFallbackReason != nil)
        #expect(failingInjector.recordedActions() == [
            .key(scancode: 0x18, isDown: true, modifiers: [.command]),
            .key(scancode: 0x18, isDown: false, modifiers: [.command]),
            .modifierFlags([])
        ])
    }

    @Test("MagnifyEventSPI constructs unposted magnify CGEvents and rejects non-finite deltas")
    func magnifySPIBuildsVerifiedEventsWithoutPosting() throws {
        for phase in ContentZoomPhase.allCases {
            let event = try #require(
                MagnifyEventSPI.makeMagnifyEvent(source: nil, phase: phase, magnificationDelta: 0.25)
            )
            let nsEvent = try #require(NSEvent(cgEvent: event))
            #expect(nsEvent.type == .magnify)
            #expect(nsEvent.phase == MagnifyEventSPI.nsEventPhase(for: phase))
            #expect(abs(nsEvent.magnification - 0.25) < 0.001)
        }
        #expect(MagnifyEventSPI.makeMagnifyEvent(source: nil, phase: .changed, magnificationDelta: .nan) == nil)
        #expect(MagnifyEventSPI.makeMagnifyEvent(source: nil, phase: .changed, magnificationDelta: .infinity) == nil)
    }

    @Test("Content zoom injects zero events when gated and resets accumulator on disable")
    func contentZoomRespectsAllInputGates() async throws {
        let injector = ZoomRecordingInjector()
        let checker = ZoomWindowChecker(validation: .notFrontmost)
        let engine = InputEngine(
            injector: injector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: checker
        )
        let sessionID = UUID()
        await engine.activateSession(sessionID, inputEnabled: true)

        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        let viewOnlyPhase = SessionPhase.active(peerID: "c1", inputEnabled: false, activeDisplayID: 1)

        try await engine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: 0.08),
            sessionID: sessionID,
            sessionPhase: activePhase
        )
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await engine.handleInput(
                .contentZoom(phase: .changed, magnificationDelta: 0.2),
                sessionID: sessionID,
                sessionPhase: viewOnlyPhase
            )
        }
        await #expect(throws: InputEngineError.sessionInactive) {
            try await engine.handleInput(
                .contentZoom(phase: .changed, magnificationDelta: 0.2),
                sessionID: sessionID,
                sessionPhase: .awaitingHandshake
            )
        }

        await engine.setInputEnabled(false, forSession: sessionID, releaseReason: .viewOnlyEnabled)
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await engine.handleInput(
                .contentZoom(phase: .changed, magnificationDelta: 0.2),
                sessionID: sessionID,
                sessionPhase: activePhase
            )
        }

        await engine.setInputEnabled(true, forSession: sessionID)
        try await engine.handleInput(
            .contentZoom(phase: .changed, magnificationDelta: 0.08),
            sessionID: sessionID,
            sessionPhase: activePhase
        )
        #expect(injector.recordedActions().isEmpty)
        #expect(await engine.magnifyFallbackCount == 0)
    }

    @Test("Focused window surface rejects content zoom when target app is not frontmost")
    func focusedWindowRejectsContentZoomWhenNotFrontmost() async throws {
        let injector = ZoomRecordingInjector()
        let checker = ZoomWindowChecker(validation: .notFrontmost)
        let engine = InputEngine(
            injector: injector,
            permissionChecker: ZoomTrustedChecker(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            liveWindowChecker: checker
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
        let surfaceZoom = try SurfaceInput(
            surfaceRevision: token.revision,
            event: .contentZoom(phase: .changed, magnificationDelta: 0.2)
        )
        await #expect(throws: InputEngineError.focusedApplicationNotFrontmost) {
            try await engine.handleSurfaceInput(surfaceZoom, sessionID: sessionID, sessionPhase: activePhase)
        }
        #expect(injector.recordedActions().isEmpty)
    }
}

extension ScrollAndZoomInputTests {
    @Test("Keyboard content zoom restores held modifier flags after synthetic Command step")
    func keyboardZoomRestoresHeldModifierFlags() {
        var tracker = HeldInputTracker()
        _ = tracker.translate(.key(scancode: 0x38, isDown: true, modifiers: [.shift]), mappedPoint: nil)
        let actions = tracker.translate(.contentZoom(phase: .changed, magnificationDelta: 0.16), mappedPoint: nil)
        #expect(actions == [
            .key(scancode: 0x18, isDown: true, modifiers: [.command]),
            .key(scancode: 0x18, isDown: false, modifiers: [.command]),
            .modifierFlags([.shift])
        ])
    }
}

private struct ActivePhaseExpectation {
    let phase: ScrollPhase
    let cgPhase: CGScrollPhase
    let nsPhase: NSEvent.Phase
}

private struct MomentumPhaseExpectation {
    let phase: ScrollMomentumPhase
    let cgPhase: CGMomentumScrollPhase
    let nsPhase: NSEvent.Phase
}

private final class ZoomRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])
    private let failMagnify: Bool

    init(failMagnify: Bool = false) {
        self.failMagnify = failMagnify
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        if failMagnify, case .magnify = action {
            throw .eventCreationFailed("magnify SPI unavailable")
        }
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }
}

private struct ZoomTrustedChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private struct ZoomWindowChecker: LiveWindowGeometryChecking {
    let validation: WindowInputValidation

    func validateWindow(_: WindowInputGeometry, target _: WindowValidationTarget) -> WindowInputValidation {
        validation
    }

    func currentPointerLocation() -> GlobalPointerPoint? {
        nil
    }
}
