import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing

@Suite("InputEngine View-Only Guard, Stuck-Input Release, and TCC Safety Tests")
struct InputEngineTests {
    @Test("View-only and inactive sessions reject InputEvent with zero injected HID calls [control:host-input-guard]")
    func viewOnlyAndInactiveSessionsInjectZeroEvents() async {
        let injector = RecordingHIDInjector()
        let checker = MutablePermissionChecker(trusted: true)
        let engine = makeUnlockedEngine(injector: injector, permissionChecker: checker)

        let events: [InputEvent] = [
            .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            .key(scancode: 0, isDown: true, modifiers: [.command]),
            .dictatedText("hello"),
            .typedText("hello", deleting: 2),
            .systemAction(.spotlight)
        ]

        let viewOnlyPhase = SessionPhase.active(peerID: "c1", inputEnabled: false, activeDisplayID: 1)
        for event in events {
            await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                try await engine.handleInput(event, sessionPhase: viewOnlyPhase)
            }
        }

        await #expect(throws: InputEngineError.sessionInactive) {
            try await engine.handleInput(events[0], sessionPhase: .awaitingHandshake)
        }
        await #expect(throws: InputEngineError.sessionInactive) {
            try await engine.handleInput(events[0], sessionPhase: .closed(reason: "revoked"))
        }

        #expect(injector.recordedActions().isEmpty)
        #expect(await engine.injectedActionCount == 0)
        #expect(checker.checkCount() == 0)
    }

    @Test(
        "Held keys, modifiers, and drag clear on stop, revocation, and view-only [control:host-input-release]",
        arguments: [InputReleaseReason.disconnect, .revocation, .viewOnlyEnabled, .stopHosting]
    )
    func releaseAllInputsClearsHeldKeysModifiersAndDrag(reason: InputReleaseReason) async throws {
        let injector = RecordingHIDInjector()
        let checker = MutablePermissionChecker(trusted: true)
        let bounds = DisplayBounds(originX: 100, originY: 50, width: 2000, height: 1000)
        let engine = makeUnlockedEngine(injector: injector, permissionChecker: checker, displayBounds: bounds)
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.5),
            sessionPhase: activePhase
        )
        try await engine.handleInput(.pointerMove(normalizedX: 0.5, normalizedY: 0.75), sessionPhase: activePhase)
        try await engine.handleInput(
            .key(scancode: 6, isDown: true, modifiers: [.command, .shift]),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .key(scancode: 0, isDown: true, modifiers: [.command, .shift]),
            sessionPhase: activePhase
        )

        #expect(await engine.hasHeldInputs)
        #expect(await engine.heldKeyCount == 2)
        #expect(await engine.heldMouseButtonCount == 1)

        injector.clear()
        await engine.releaseAllInputs(reason: reason)

        #expect(await engine.hasHeldInputs == false)
        #expect(await engine.heldKeyCount == 0)
        #expect(await engine.heldMouseButtonCount == 0)
        #expect(await engine.activeModifiers.isEmpty)
        #expect(await engine.lastReleaseReason == reason)
        #expect(injector.recordedActions() == [
            .mouseButton(button: .left, isDown: false, x: 1100, y: 800),
            .key(scancode: 0, isDown: false, modifiers: []),
            .key(scancode: 6, isDown: false, modifiers: []),
            .modifierFlags([])
        ])

        injector.clear()
        await engine.releaseAllInputs(reason: reason)
        #expect(injector.recordedActions().isEmpty)
    }

    @Test("Mid-session Accessibility TCC loss preserves denied releases and retries when trust returns")
    func accessibilityLossMidSessionReleasesHeldInputsAndBlocksInjection() async throws {
        let checker = MutablePermissionChecker(trusted: true)
        let injector = RecordingHIDInjector(permissionGate: checker)
        let engine = makeUnlockedEngine(
            injector: injector,
            permissionChecker: checker,
            displayBounds: DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        let sessionID = UUID()
        await engine.activateSession(sessionID, inputEnabled: true)
        try await engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            sessionID: sessionID,
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .key(scancode: 4, isDown: true, modifiers: [.option]),
            sessionID: sessionID,
            sessionPhase: activePhase
        )
        #expect(await engine.hasHeldInputs)

        checker.setTrusted(false)
        injector.clear()

        await #expect(throws: InputEngineError.accessibilityPermissionMissing) {
            try await engine.handleInput(
                .pointerMove(normalizedX: 0.75, normalizedY: 0.75),
                sessionID: sessionID,
                sessionPhase: activePhase
            )
        }
        #expect(await engine.lastReleaseReason == .permissionRevoked)
        #expect(injector.recordedActions().isEmpty)
        #expect(await engine.hasHeldInputs)
        #expect(await engine.hasPendingReleases)

        checker.setTrusted(true)
        await engine.setInputEnabled(true, forSession: sessionID)
        try await engine.handleInput(
            .pointerMove(normalizedX: 0.75, normalizedY: 0.75),
            sessionID: sessionID,
            sessionPhase: activePhase
        )
        #expect(await engine.hasHeldInputs == false)
        #expect(await engine.hasPendingReleases == false)
        #expect(injector.recordedActions() == [
            .mouseButton(button: .left, isDown: false, x: 500, y: 500),
            .key(scancode: 4, isDown: false, modifiers: []),
            .modifierFlags([]),
            .mouseMove(x: 750, y: 750)
        ])
    }

    @Test("HeldInputTracker emits drag during held move and strips CR/LF for no-Return dictation")
    func trackerEmitsDragAndStripsReturnFromDictation() async throws {
        let injector = RecordingHIDInjector()
        let checker = MutablePermissionChecker(trusted: true)
        let engine = makeUnlockedEngine(
            injector: injector,
            permissionChecker: checker,
            displayBounds: DisplayBounds(originX: 0, originY: 0, width: 1000, height: 500)
        )
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(.pointerMove(normalizedX: 0.25, normalizedY: 0.5), sessionPhase: activePhase)
        try await engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.5),
            sessionPhase: activePhase
        )
        try await engine.handleInput(.pointerMove(normalizedX: 0.75, normalizedY: 0.75), sessionPhase: activePhase)
        try await engine.handleInput(.dictatedText("ship vetro\r\nnow\n"), sessionPhase: activePhase)
        try await engine.handleInput(.typedText("one\r\ntwo\u{1B}"), sessionPhase: activePhase)
        try await engine.handleInput(.typedText(""), sessionPhase: activePhase)
        try await engine.handleInput(.systemAction(.missionControl), sessionPhase: activePhase)

        #expect(injector.recordedActions() == [
            .mouseMove(x: 250, y: 250),
            .mouseButton(button: .left, isDown: true, x: 250, y: 250),
            .mouseDragged(button: .left, x: 750, y: 375),
            .unicodeText("ship vetronow"),
            .unicodeText("one\ntwo"),
            .key(scancode: 126, isDown: true, modifiers: [.control]),
            .key(scancode: 126, isDown: false, modifiers: [.control]),
            .modifierFlags([])
        ])
    }

    #if os(macOS)
        @Test("CGEventInjector clamps huge and non-finite scroll deltas to Int32 before conversion")
        func scrollWheelDeltaClampsBeforeIntegerConversion() {
            #expect(CGEventInjector.clampedScrollWheelDelta(Double(Float.greatestFiniteMagnitude)) == Int32.max)
            #expect(CGEventInjector.clampedScrollWheelDelta(-Double(Float.greatestFiniteMagnitude)) == Int32.min)
            #expect(CGEventInjector.clampedScrollWheelDelta(.nan) == 0)
            #expect(CGEventInjector.clampedScrollWheelDelta(.infinity) == 0)
            #expect(CGEventInjector.clampedScrollWheelDelta(-3.6) == -4)
        }
    #endif

    @Test("Queued key-down with stale active phase is rejected after atomic disable-and-release")
    func queuedKeyDownWithStalePhaseRejectedAfterDisableAndRelease() async throws {
        let injector = RecordingHIDInjector()
        let checker = MutablePermissionChecker(trusted: true)
        let engine = makeUnlockedEngine(injector: injector, permissionChecker: checker)
        let staleActivePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        let firstSession = UUID()

        await engine.activateSession(firstSession, inputEnabled: true)
        try await engine.handleInput(
            .key(scancode: 6, isDown: true, modifiers: [.command]),
            sessionID: firstSession,
            sessionPhase: staleActivePhase
        )
        #expect(await engine.hasHeldInputs)

        injector.clear()
        await engine.setInputEnabled(false, forSession: firstSession, releaseReason: .viewOnlyEnabled)
        #expect(await engine.hasHeldInputs == false)
        #expect(injector.recordedActions() == [
            .key(scancode: 6, isDown: false, modifiers: []),
            .modifierFlags([])
        ])

        injector.clear()
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await engine.handleInput(
                .key(scancode: 7, isDown: true, modifiers: []),
                sessionID: firstSession,
                sessionPhase: staleActivePhase
            )
        }
        #expect(injector.recordedActions().isEmpty)
        #expect(await engine.hasHeldInputs == false)

        let replacementSession = UUID()
        await engine.activateSession(replacementSession, inputEnabled: true)
        try await engine.handleInput(
            .key(scancode: 8, isDown: true, modifiers: []),
            sessionID: replacementSession,
            sessionPhase: staleActivePhase
        )
        await engine.endSession(firstSession, reason: .disconnect)
        #expect(await engine.hasHeldInputs)

        await engine.endSession(replacementSession, reason: .revocation)
        #expect(await engine.hasHeldInputs == false)
        await #expect(throws: InputEngineError.sessionInactive) {
            try await engine.handleInput(
                .key(scancode: 9, isDown: true, modifiers: []),
                sessionID: replacementSession,
                sessionPhase: staleActivePhase
            )
        }
    }

    #if os(macOS)
        @Test("CGEvent unicode chunking never splits UTF-16 surrogate pairs at the 20-unit limit")
        func cgEventUnicodeChunkingPreservesSurrogatePairs() {
            let text = String(repeating: "a", count: 19) + "🚀" + String(repeating: "b", count: 19) + "🎉"
            let chunks = CGEventInjector.utf16EventChunks(for: text, maxUnits: 20)
            #expect(chunks.count == 3)
            for chunk in chunks {
                #expect(chunk.count <= 20)
                let decoded = String(decoding: chunk, as: UTF16.self)
                #expect(!decoded.contains("\u{FFFD}"))
            }
            let reconstructed = chunks.map { String(decoding: $0, as: UTF16.self) }.joined()
            #expect(reconstructed == text)
        }

        @Test("Held modifier flags propagate to mouse CGEvents and modifier keys emit flagsChanged")
        func heldModifierPropagatesToMouseAndModifierCGEvents() throws {
            let mouseDown = try #require(
                CGEventInjector.makeMouseEvent(
                    source: nil,
                    type: .leftMouseDown,
                    button: .left,
                    point: GlobalPointerPoint(x: 120, y: 240),
                    modifiers: [.command, .shift]
                )
            )
            #expect(mouseDown.flags.contains(.maskCommand))
            #expect(mouseDown.flags.contains(.maskShift))

            let modifierDown = try #require(
                CGEventInjector.makeKeyEvent(source: nil, scancode: 0x37, isDown: true, modifiers: [.command])
            )
            #expect(modifierDown.type == .flagsChanged)
            #expect(modifierDown.flags.contains(.maskCommand))

            let modifierUp = try #require(
                CGEventInjector.makeKeyEvent(source: nil, scancode: 0x37, isDown: false, modifiers: [])
            )
            #expect(modifierUp.type == .flagsChanged)
            #expect(!modifierUp.flags.contains(.maskCommand))

            let letterDown = try #require(
                CGEventInjector.makeKeyEvent(source: nil, scancode: 0x00, isDown: true, modifiers: [.command])
            )
            #expect(letterDown.type == .keyDown)
            #expect(letterDown.flags.contains(.maskCommand))
        }
    #endif

    @Test("Held Command modifier attaches to clicks and clears on key-up or releaseAllInputs")
    func heldModifierAttachesToMouseClickAndClearsOnRelease() async throws {
        let injector = RecordingHIDInjector()
        let checker = MutablePermissionChecker(trusted: true)
        let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
        let engine = makeUnlockedEngine(injector: injector, permissionChecker: checker, displayBounds: bounds)
        let activePhase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)

        try await engine.handleInput(
            .key(scancode: 0x37, isDown: true, modifiers: [.command]),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .pointerMove(normalizedX: 0.75, normalizedY: 0.5),
            sessionPhase: activePhase
        )
        try await engine.handleInput(
            .pointerButton(button: .left, isDown: false, normalizedX: 0.75, normalizedY: 0.5),
            sessionPhase: activePhase
        )
        try await engine.handleInput(.key(scancode: 0x37, isDown: false, modifiers: []), sessionPhase: activePhase)

        #expect(injector.recordedActions() == [
            .key(scancode: 0x37, isDown: true, modifiers: [.command]),
            .mouseButton(button: .left, isDown: true, x: 500, y: 500, modifiers: [.command]),
            .mouseDragged(button: .left, x: 750, y: 500, modifiers: [.command]),
            .mouseButton(button: .left, isDown: false, x: 750, y: 500, modifiers: [.command]),
            .key(scancode: 0x37, isDown: false, modifiers: [])
        ])
        #expect(await engine.hasHeldInputs == false)
    }
}

extension InputEngineTests {
    @Test(
        "A drawing never starts on a covered path and always lifts at its last valid position",
        arguments: [0, 1, 2]
    )
    func localDrawing(stop: Int) async {
        let injector = RecordingHIDInjector()
        let engine = makeUnlockedEngine(injector: injector, permissionChecker: MutablePermissionChecker(trusted: true))
        let path = [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 20), CGPoint(x: 30, y: 30)]
        let result = await engine.drawLocalStroke(
            path,
            in: "com.example.draw",
            while: { true },
            contains: { point in
                if stop == 0 { return point.x < 30 }
                return stop == 2 || injector.recordedActions().count < 2
            }
        )
        let posted = injector.recordedActions()
        if stop == 0 {
            #expect(posted.isEmpty && result == .changed)
        } else {
            let end = Double(stop == 1 ? 20 : 30)
            #expect(posted.first == .mouseButton(button: .left, isDown: true, x: 10, y: 10))
            #expect(posted.last == .mouseButton(button: .left, isDown: false, x: end, y: end))
            #expect(result == (stop == 1 ? .unconfirmed : .done))
        }
        #expect(await !engine.hasHeldInputs)
    }
}

private func makeUnlockedEngine(
    injector: any HIDEventInjector,
    permissionChecker: any AccessibilityPermissionChecking,
    displayBounds: DisplayBounds = .defaultBounds
) -> InputEngine {
    InputEngine(
        injector: injector,
        permissionChecker: permissionChecker,
        sessionSecurityChecker: UnlockedInputSecurityChecker(),
        displayBounds: displayBounds
    )
}

private final class RecordingHIDInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])
    private let permissionGate: MutablePermissionChecker?

    init(permissionGate: MutablePermissionChecker? = nil) {
        self.permissionGate = permissionGate
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        if let permissionGate, !permissionGate.currentTrustWithoutCounting() {
            throw .accessibilityPermissionMissing
        }
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }

    func clear() {
        actions.withLock { $0.removeAll() }
    }
}

private final class MutablePermissionChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private let state: Mutex<(trusted: Bool, checks: Int)>

    init(trusted: Bool) {
        state = Mutex((trusted: trusted, checks: 0))
    }

    func isAccessibilityTrusted() -> Bool {
        state.withLock { current in
            current.checks += 1
            return current.trusted
        }
    }

    func currentTrustWithoutCounting() -> Bool {
        state.withLock { $0.trusted }
    }

    func setTrusted(_ trusted: Bool) {
        state.withLock { $0.trusted = trusted }
    }

    func checkCount() -> Int {
        state.withLock { $0.checks }
    }
}
