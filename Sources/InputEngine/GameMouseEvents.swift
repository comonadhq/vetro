#if os(macOS)
    import CoreGraphics
    import CoreProtocol

    extension CGEventInjector {
        func postGame(_ action: GameAction) throws(InputEngineError) {
            switch action {
            case let .turn(turn): try postTurn(turn)
            case let .gamepad(state):
                guard let gamepad else {
                    if state == .neutral { return }
                    throw .eventCreationFailed("No virtual gamepad is available")
                }
                try gamepad.send(GamepadReport.encode(state))
            }
        }

        private func postTurn(_ turn: MouseTurn) throws(InputEngineError) {
            guard let event = try Self.makeTurnEvent(source: requireEventSource(), turn) else {
                throw .eventCreationFailed("failed to construct mouse turn CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }

        static func makeTurnEvent(source: CGEventSource?, _ turn: MouseTurn) -> CGEvent? {
            let event = makeMouseEvent(
                source: source,
                type: turn.button.map(dragEventType) ?? .mouseMoved,
                button: turn.button ?? .left,
                point: turn.place,
                modifiers: turn.modifiers
            )
            for field in [CGEventField.mouseEventDeltaX, .eventUnacceleratedPointerMovementX] {
                event?.setIntegerValueField(field, value: Int64(turn.deltaX))
            }
            for field in [CGEventField.mouseEventDeltaY, .eventUnacceleratedPointerMovementY] {
                event?.setIntegerValueField(field, value: Int64(turn.deltaY))
            }
            return event
        }
    }
#endif
