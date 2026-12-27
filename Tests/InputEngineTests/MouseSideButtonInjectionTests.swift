#if os(macOS)
    import AppKit
    import CoreGraphics
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import InputEngine

    @Suite("The Side Buttons and the Hover of a Mouse on the Mac")
    struct MouseSideButtonInjectionTests {
        private static let sessionID = UUID()
        private static let phase = SessionPhase.active(peerID: "ipad", inputEnabled: true, activeDisplayID: 1)

        @Test("A Mac app reads button 3 for Back and button 4 for Forward [control:mouse-side-event]", arguments: [
            (MouseButton.left, 0), (.right, 1), (.middle, 2), (.back, 3), (.forward, 4)
        ])
        @MainActor
        func appReadsTheButtonNumber(button: MouseButton, number: Int) throws {
            let types: [NSEvent.EventType] = switch button {
            case .left: [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
            case .right: [.rightMouseDown, .rightMouseUp, .rightMouseDragged]
            case .middle, .back, .forward: [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
            }
            let posted = [
                CGEventInjector.buttonEventType(for: button, isDown: true),
                CGEventInjector.buttonEventType(for: button, isDown: false),
                CGEventInjector.dragEventType(for: button)
            ]
            for (type, expected) in zip(posted, types) {
                let event = try #require(CGEventInjector.makeMouseEvent(
                    source: nil,
                    type: type,
                    button: button,
                    point: GlobalPointerPoint(x: 10, y: 20)
                ))
                let read = try #require(NSEvent(cgEvent: event))
                #expect(read.buttonNumber == number)
                #expect(read.type == expected)
            }
        }

        @Test("A move with no button is a hover, and a move with a side button is a drag [control:mouse-hover-move]")
        func movesFollowTheHeldButton() async throws {
            let injector = ActionLog()
            let engine = await makeEngine(injector)
            try await send(.pointerMove(normalizedX: 0.25, normalizedY: 0.25), to: engine)
            try await send(button(.back, isDown: true), to: engine)
            try await send(.pointerMove(normalizedX: 0.75, normalizedY: 0.75), to: engine)
            try await send(button(.back, isDown: false), to: engine)
            try await send(.pointerMove(normalizedX: 0.125, normalizedY: 0.125), to: engine)

            #expect(injector.actions == [
                .mouseMove(x: 250, y: 250),
                .mouseButton(button: .back, isDown: true, x: 500, y: 500),
                .mouseDragged(button: .back, x: 750, y: 750),
                .mouseButton(button: .back, isDown: false, x: 500, y: 500),
                .mouseMove(x: 125, y: 125)
            ])
        }

        @Test("In View-Only, 0 moves and 0 buttons reach the Mac, and each end releases [control:mouse-side-gate]")
        func eachEndReleasesTheSideButtons() async throws {
            let blocked = SessionPhase.active(peerID: "ipad", inputEnabled: false, activeDisplayID: 1)
            let injector = ActionLog()
            let engine = await makeEngine(injector)
            let events = [InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5)]
                + MouseButton.allCases.map { button($0, isDown: true) }
            for event in events {
                await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                    try await engine.handleInput(event, sessionID: Self.sessionID, sessionPhase: blocked)
                }
            }
            #expect(injector.actions.isEmpty)

            for reason in [InputReleaseReason.disconnect, .viewOnlyEnabled, .screenLocked, .surfaceChanged] {
                try await send(button(.back, isDown: true), to: engine)
                try await send(button(.forward, isDown: true), to: engine)
                injector.clear()
                await engine.releaseAllInputs(reason: reason)
                #expect(injector.actions == [
                    .mouseButton(button: .back, isDown: false, x: 500, y: 500),
                    .mouseButton(button: .forward, isDown: false, x: 500, y: 500)
                ])
                #expect(await engine.heldMouseButtonCount == 0)
            }
        }

        private func button(_ button: MouseButton, isDown: Bool) -> InputEvent {
            .pointerButton(button: button, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5)
        }

        private func send(_ event: InputEvent, to engine: InputEngine) async throws {
            try await engine.handleInput(event, sessionID: Self.sessionID, sessionPhase: Self.phase)
        }

        private func makeEngine(_ injector: ActionLog) async -> InputEngine {
            let engine = InputEngine(
                injector: injector,
                permissionChecker: AllowedInput(),
                sessionSecurityChecker: AllowedInput(),
                displayBounds: DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
            )
            await engine.activateSession(Self.sessionID, inputEnabled: true)
            return engine
        }
    }

    private struct AllowedInput: AccessibilityPermissionChecking, InputSessionSecurityChecking {
        func isAccessibilityTrusted() -> Bool {
            true
        }

        func isScreenLocked() -> Bool {
            false
        }

        func isSecureEventInputEnabled() -> Bool {
            false
        }
    }

    private final class ActionLog: HIDEventInjector {
        private let log = Mutex<[InjectedHIDAction]>([])

        var actions: [InjectedHIDAction] {
            log.withLock { $0 }
        }

        func clear() {
            log.withLock { $0.removeAll() }
        }

        func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            log.withLock { $0.append(action) }
        }
    }
#endif
