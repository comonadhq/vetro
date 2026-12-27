#if os(macOS)
    import AppKit
    import CoreProtocol
    import Testing
    @testable import InputEngine

    @Suite("The mouse of the gamepad on the Mac")
    struct GameMouseTests {
        private static let pointer = GlobalPointerPoint(x: 300, y: 200)

        @Test("A turn moves the view and not the pointer, also with a button down [control:game-turn]")
        func turnKeepsThePointer() async throws {
            let mac = GameMac()
            let engine = try await GameMac.engine(injector: mac, mac: mac)
            try await GameMac.send(.gameMouse(.turn(deltaX: 7, deltaY: -3)), to: engine)
            try await GameMac.send(.gameMouse(.button(.right, isDown: true)), to: engine)
            try await GameMac.send(.gameMouse(.turn(deltaX: -1, deltaY: 0)), to: engine)
            try await GameMac.send(.gameMouse(.button(.right, isDown: false)), to: engine)
            #expect(mac.actions == [
                .game(.turn(turn(7, -3, nil))),
                .mouseButton(button: .right, isDown: true, x: 300, y: 200),
                .game(.turn(turn(-1, 0, .right))),
                .mouseButton(button: .right, isDown: false, x: 300, y: 200)
            ])
        }

        @Test("A game reads the turn from the event, and the event stays at the pointer [control:game-turn-event]")
        @MainActor
        func gameReadsTheTurn() throws {
            for (button, type) in [(nil, NSEvent.EventType.mouseMoved), (.left, .leftMouseDragged)]
                as [(MouseButton?, NSEvent.EventType)] {
                let made = CGEventInjector.makeTurnEvent(source: nil, turn(7, -3, button, modifiers: .shift))
                let event = try #require(made)
                let read = try #require(NSEvent(cgEvent: event))
                #expect(read.type == type)
                #expect((read.deltaX, read.deltaY) == (7, -3))
                #expect(event.location == CGPoint(x: 300, y: 200))
                #expect(event.getIntegerValueField(.eventUnacceleratedPointerMovementX) == 7)
                #expect(event.getIntegerValueField(.eventUnacceleratedPointerMovementY) == -3)
                #expect(read.modifierFlags.contains(.shift))
            }
        }

        @Test("With the pointer beside the picture, the press goes to its middle [control:game-place]")
        func pressStaysInThePicture() async throws {
            let beside = [GlobalPointerPoint(x: 99, y: 200), GlobalPointerPoint(x: 1100, y: 200), nil]
            for (isWindow, middle, places) in [
                (false, GlobalPointerPoint(x: 600, y: 400), beside),
                (true, GlobalPointerPoint(x: 400, y: 300), beside + [GlobalPointerPoint(x: 300, y: 199)])
            ] {
                for place in places {
                    let mac = GameMac()
                    mac.movePointer(to: place)
                    let engine = try await GameMac.engine(injector: mac, mac: mac, isWindow: isWindow)
                    try await GameMac.send(.gameMouse(.button(.left, isDown: true)), to: engine)
                    #expect(mac.actions == [.mouseButton(button: .left, isDown: true, x: middle.x, y: middle.y)])
                }
            }
        }

        @Test("In View-Only and under another window, 0 events reach the Mac [control:game-gate]")
        func blockedMacGetsNothing() async throws {
            let mac = GameMac()
            let engine = try await GameMac.engine(injector: mac, mac: mac, isWindow: true)
            let blocked = SessionPhase.active(peerID: "phone", inputEnabled: false, activeDisplayID: 1)
            let inputs = [
                DeviceInput.gameMouse(.turn(deltaX: 1, deltaY: 1)), .gameMouse(.button(.left, isDown: true)),
                .gamepad(GamepadState(buttons: .a))
            ]
            for input in inputs {
                await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                    try await GameMac.send(input, to: engine, phase: blocked)
                }
            }
            mac.movePointer(to: GlobalPointerPoint(x: 301, y: 200))
            for input in inputs.dropLast() {
                await #expect(throws: InputEngineError.surfaceOccluded) {
                    try await GameMac.send(input, to: engine)
                }
            }
            #expect(mac.actions.isEmpty)
        }

        @Test("A lift goes out one time, also when the pointer left or the first try failed [control:game-lift]")
        func liftAlwaysGoesOut() async throws {
            let mac = GameMac()
            let engine = try await GameMac.engine(injector: mac, mac: mac)
            let lift = InjectedHIDAction.mouseButton(button: .left, isDown: false, x: 300, y: 200)
            try await GameMac.send(.gameMouse(.button(.left, isDown: false)), to: engine)
            #expect(mac.actions.isEmpty)
            try await GameMac.send(.gameMouse(.button(.left, isDown: true)), to: engine)
            mac.movePointer(to: GlobalPointerPoint(x: 0, y: 0))
            mac.failNext()
            await #expect(throws: InputEngineError.self) {
                try await GameMac.send(.gameMouse(.button(.left, isDown: false)), to: engine)
            }
            #expect(await engine.hasHeldInputs)
            try await GameMac.send(.gameMouse(.button(.left, isDown: false)), to: engine)
            #expect(mac.actions.dropFirst() == [lift])
            #expect(await engine.hasHeldInputs == false)
        }

        private func turn(
            _ deltaX: Int,
            _ deltaY: Int,
            _ button: MouseButton?,
            modifiers: KeyModifiers = []
        ) -> MouseTurn {
            MouseTurn(deltaX: deltaX, deltaY: deltaY, place: Self.pointer, button: button, modifiers: modifiers)
        }
    }
#endif
