#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import InputEngine

    @MainActor
    @Suite("Drawn Keys and Hardware Keys in the Input Engine")
    struct DrawnKeyInputTests {
        private let phase = SessionPhase.active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)

        @Test("A hardware key keeps its position, and a drawn key follows its label [control:hardware-key-position]")
        func hardwareKeysKeepTheirPosition() async throws {
            let mac = try LayoutMac(SystemLayout("French").keys)
            let engine = engine(of: mac)
            for event in Self.tap(0x00, names: .position) + Self.tap(0x00, names: .usLabel) {
                try await engine.handleInput(event, sessionPhase: phase)
            }
            #expect(mac.takeActions() == [
                .key(scancode: 0x00, isDown: true, modifiers: []), .key(scancode: 0x00, isDown: false, modifiers: []),
                .key(scancode: 0x0C, isDown: true, modifiers: []), .key(scancode: 0x0C, isDown: false, modifiers: [])
            ])
            #expect(await !engine.hasHeldInputs)
        }

        @Test("A release lifts the pressed key after a change of the layout [control:drawn-key-layout-change]")
        func releaseLiftsThePressedKey() async throws {
            let french = try SystemLayout("French").keys
            let mac = LayoutMac(french)
            let engine = engine(of: mac)
            try await engine.handleInput(Self.press(0x00), sessionPhase: phase)
            try mac.select(SystemLayout("US").keys)
            try await engine.handleInput(Self.lift(0x00), sessionPhase: phase)
            #expect(mac.takeActions() == [
                .key(scancode: 0x0C, isDown: true, modifiers: []), .key(scancode: 0x0C, isDown: false, modifiers: [])
            ])

            mac.select(french)
            try await engine.handleInput(Self.press(0x00), sessionPhase: phase)
            try mac.select(SystemLayout("US").keys)
            try await engine.handleInput(Self.press(0x00), sessionPhase: phase)
            await engine.releaseAllInputs(reason: .disconnect)
            let actions = mac.takeActions()
            #expect(actions.contains(.key(scancode: 0x0C, isDown: false, modifiers: [])))
            #expect(MacKeyLayoutTests.keysLeftDown(by: actions).isEmpty)
            try await engine.handleInput(Self.lift(0x00), sessionPhase: phase)
            #expect(mac.takeActions().isEmpty)
            #expect(await !engine.hasHeldInputs)
        }

        @Test(
            "A key that a drawn and a hardware key hold goes up with the last one [control:drawn-key-shared-hold]",
            arguments: [KeyName.position, .usLabel], [KeyName.position, .usLabel]
        )
        func sharedKeyGoesUpWithTheLastHold(firstPress: KeyName, firstLift: KeyName) throws {
            let layout = try SystemLayout("French").keys
            func move(_ names: KeyName, isDown: Bool, in tracker: inout HeldInputTracker) -> [InjectedHIDAction] {
                let scancode: UInt16 = names == .position ? 0x0C : 0x00
                return tracker.translate(
                    .key(scancode: scancode, isDown: isDown, modifiers: [], names: names),
                    mappedPoint: nil,
                    layout: layout
                )
            }
            func both(from first: KeyName) -> [KeyName] {
                first == .position ? [.position, .usLabel] : [.usLabel, .position]
            }
            let up = InjectedHIDAction.key(scancode: 0x0C, isDown: false, modifiers: [])
            var tracker = HeldInputTracker()
            for names in both(from: firstPress) {
                #expect(move(names, isDown: true, in: &tracker) == [.key(scancode: 0x0C, isDown: true, modifiers: [])])
            }
            var lost = tracker
            #expect(lost.releaseAllActions() == [up])
            #expect(!lost.hasHeldInputs)

            #expect(both(from: firstLift).map { move($0, isDown: false, in: &tracker) } == [[], [up]])
            #expect(!tracker.hasHeldInputs)
        }

        @Test("A drawn ^ lifts no dead key and no Space of a hardware keyboard [control:drawn-key-dead-hold]")
        func deadKeyStaysWithTheHardware() throws {
            let layout = try SystemLayout("German").keys
            let sign = layout.press(ofLabel: 0x16, with: .shift)
            #expect(sign.isDeadKey)
            for held in [sign.scancode, 0x31] {
                let hardware = [true, false].map { InputEvent.key(scancode: held, isDown: $0, modifiers: []) }
                let drawn = [(true, KeyModifiers.shift), (false, [])].map { isDown, modifiers in
                    InputEvent.key(scancode: 0x16, isDown: isDown, modifiers: modifiers, names: .usLabel)
                }
                var tracker = HeldInputTracker()
                let lifts = [hardware[0], drawn[0], drawn[1], hardware[1]].map { event in
                    tracker.translate(event, mappedPoint: nil, layout: layout)
                        .count { $0 == .key(scancode: held, isDown: false, modifiers: []) }
                }
                #expect(lifts == [0, 0, 0, 1], "\(held)")
                #expect(!tracker.hasHeldInputs)
            }
        }

        @Test("A zoom step leaves out a key that a hardware keyboard holds [control:content-zoom-held-key]")
        func zoomLeavesAHeldKey() throws {
            let layout = try SystemLayout("German").keys
            let plus = layout.zoomPress(isIn: true).scancode
            var tracker = HeldInputTracker()
            func zoom(_ delta: Double) -> [InjectedHIDAction] {
                tracker.translateContentZoomKeySteps(phase: .changed, magnificationDelta: delta, layout: layout)
            }
            func hold(_ isDown: Bool) -> [InjectedHIDAction] {
                tracker.translate(.key(scancode: plus, isDown: isDown, modifiers: []), mappedPoint: nil, layout: layout)
            }
            #expect(hold(true).count == 1)
            #expect(zoom(0.3).isEmpty)
            #expect(hold(false) == [.key(scancode: plus, isDown: false, modifiers: [])])
            #expect(zoom(0.02).isEmpty)
            #expect(zoom(0.1).count == 3)
        }

        @Test("The assistant shortcut follows its label [control:companion-shortcut-layout]")
        func assistantShortcutFollowsItsLabel() async throws {
            let mac = try LayoutMac(SystemLayout("French").keys)
            let engine = engine(of: mac)
            let sessionID = UUID()
            await engine.activateSession(sessionID, inputEnabled: true)
            let token = try await engine.beginSurfaceChange(sessionID: sessionID, reason: .selection)
            #expect(await engine.commitSurface(
                .display(surface: token, id: 1, bounds: .defaultBounds), token: token
            ))
            let result = try await engine.sendCompanionShortcut(
                ShortcutKeyStroke(scancode: 0x00, modifiers: .option),
                surfaceRevision: token.revision,
                sessionID: sessionID,
                sessionPhase: phase,
                while: { true }
            )
            #expect(result == .shortcutSent)
            #expect(mac.takeActions() == [
                .key(scancode: 0x0C, isDown: true, modifiers: .option),
                .key(scancode: 0x0C, isDown: false, modifiers: [])
            ])
        }

        @Test("Both output paths press the French 1 with Shift and lift both [control:drawn-key-output-paths]")
        func bothOutputPathsAddTheShift() throws {
            let layout = try SystemLayout("French").keys
            let keyboard = KeyboardLog()
            let events = Mutex<[PostedKey]>([])
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                keyLayoutProvider: { layout },
                postKeyboardCGEvent: { event in events.withLock { $0.append(PostedKey(event)) } }
            )
            for isSecure in [false, true] {
                var tracker = HeldInputTracker()
                for event in Self.tap(0x12, names: .usLabel) {
                    for action in tracker.translate(event, mappedPoint: nil, layout: injector.keyLayout) {
                        try injector.inject(action, secureInputActive: isSecure)
                    }
                }
            }
            #expect(events.withLock(\.self) == [
                PostedKey(scancode: 0x12, isDown: true, hasShift: true),
                PostedKey(scancode: 0x12, isDown: false, hasShift: false)
            ])
            #expect(keyboard.states == [KeyboardReportState(modifiers: 0x02, usages: [0x1E]), .neutral])
        }

        @Test("A held Shift waits while a drawn mark needs none [control:drawn-key-held-shift]")
        func heldShiftComesBack() throws {
            let layout = try SystemLayout("French").keys
            let keyboard = KeyboardLog()
            let injector = CGEventInjector(virtualKeyboard: keyboard, postKeyboardCGEvent: { _ in })
            var tracker = HeldInputTracker()
            let events: [InputEvent] = [
                .key(scancode: 0x38, isDown: true, modifiers: .shift),
                .key(scancode: 0x12, isDown: true, modifiers: .shift, names: .usLabel),
                .key(scancode: 0x12, isDown: false, modifiers: .shift, names: .usLabel),
                .key(scancode: 0x38, isDown: false, modifiers: [])
            ]
            for event in events {
                for action in tracker.translate(event, mappedPoint: nil, layout: layout) {
                    try injector.inject(action, secureInputActive: true)
                }
            }
            #expect(keyboard.states == [
                KeyboardReportState(modifiers: 0x02),
                KeyboardReportState(modifiers: 0, usages: [0x25]),
                KeyboardReportState(modifiers: 0x02),
                .neutral
            ])
        }

        @Test("The snapshot holds the keys of the layout that the Mac uses now [control:drawn-key-live-layout]")
        func snapshotHoldsTheSelectedLayout() {
            let snapshot = ASCIICapableLayoutSnapshot(observeSystemChanges: false)
            #expect(snapshot.keyLayout == .currentSystem())
            #expect(snapshot.keyLayout != MacKeyLayout())
            snapshot.refresh()
            #expect(snapshot.keyLayout == .currentSystem())
        }

        @Test("A follower of the snapshot gets the layout at once and after each change [control:layout-follower]")
        func followerGetsEachLayout() {
            let snapshot = ASCIICapableLayoutSnapshot(observeSystemChanges: false)
            var seen: [MacKeyLayout] = []
            snapshot.follow { seen.append($0) }
            #expect(seen == [.currentSystem()])
            snapshot.refresh()
            #expect(seen == [.currentSystem(), .currentSystem()])
        }

        private func engine(of mac: LayoutMac) -> InputEngine {
            InputEngine(injector: mac, permissionChecker: mac, sessionSecurityChecker: mac)
        }

        private static func press(_ label: UInt16) -> InputEvent {
            .key(scancode: label, isDown: true, modifiers: [], names: .usLabel)
        }

        private static func lift(_ label: UInt16) -> InputEvent {
            .key(scancode: label, isDown: false, modifiers: [], names: .usLabel)
        }

        private static func tap(_ scancode: UInt16, names: KeyName) -> [InputEvent] {
            [true, false].map { .key(scancode: scancode, isDown: $0, modifiers: [], names: names) }
        }
    }

    private struct PostedKey: Equatable, Sendable {
        let scancode: Int64
        let isDown: Bool
        let hasShift: Bool

        init(scancode: Int64, isDown: Bool, hasShift: Bool) {
            self.scancode = scancode
            self.isDown = isDown
            self.hasShift = hasShift
        }

        init(_ event: CGEvent) {
            self.init(
                scancode: event.getIntegerValueField(.keyboardEventKeycode),
                isDown: event.type == .keyDown,
                hasShift: event.flags.contains(.maskShift)
            )
        }
    }

    final class KeyboardLog: VirtualKeyboardPort {
        private struct State {
            var reports: [Data] = []
            var untilFailure: Int?
        }

        private let state: Mutex<State>

        init(failing index: Int? = nil) {
            state = Mutex(State(untilFailure: index))
        }

        var states: [KeyboardReportState?] {
            state.withLock(\.reports).map(KeyboardReport.decode)
        }

        func send(_ report: Data) throws(InputEngineError) {
            let arrives = state.withLock { state in
                defer { state.untilFailure = state.untilFailure.map { $0 - 1 } }
                guard state.untilFailure != 0 else { return false }
                state.reports.append(report)
                return true
            }
            if !arrives { throw .eventCreationFailed("no report") }
        }

        func close() {}
    }
#endif
