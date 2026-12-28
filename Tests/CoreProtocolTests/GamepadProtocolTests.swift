import CoreProtocol
import Foundation
import Testing

@Suite("The gamepad on the wire")
struct GamepadProtocolTests {
    @Test("A turn, a button and the full state keep their bytes [control:gamepad-wire]")
    func messagesKeepTheirBytes() throws {
        #expect(ProtocolFeatureSet.gamepad.rawValue == UInt64(1) << 36)
        let state = GamepadState(
            leftStick: GamepadStick(x: 0x0102, y: -2),
            rightStick: GamepadStick(x: -.max, y: .max),
            leftTrigger: 3,
            rightTrigger: 255,
            buttons: [.a, .right]
        )
        for (input, bytes) in [
            (DeviceInput.gameMouse(.turn(deltaX: 258, deltaY: -1)), [UInt8(23), 1, 1, 2, 0xFF, 0xFF]),
            (.gameMouse(.button(.right, isDown: true)), [23, 2, 1, 1]),
            (.gameMouse(.button(.left, isDown: false)), [23, 2, 0, 0]),
            (.gamepad(state), [24, 1, 2, 0xFF, 0xFE, 0x80, 1, 0x7F, 0xFF, 3, 0xFF, 0x20, 1]),
            (.gamepad(.neutral), [24] + [UInt8](repeating: 0, count: 12))
        ] {
            #expect(try InputEvent.device(input).encode() == Data(bytes))
            #expect(try InputEvent.decode(Data(bytes)) == .device(input))
        }
    }

    @Test(
        "An unknown kind, button or stick value does not pass [control:gamepad-wire-limit]",
        arguments: [
            [23, 3, 0, 0], [23, 2, 9, 1], [23, 1, 0, 0, 0],
            [24, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            [24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x40, 0]
        ] as [[UInt8]]
    )
    func wrongMessagesDoNotPass(bytes: [UInt8]) {
        #expect(throws: ProtocolError.self) { _ = try InputEvent.decode(Data(bytes)) }
    }

    @Test("A stick keeps its range and its center [control:gamepad-stick]")
    func stickHasItsRange() {
        for (stick, steps) in [
            (GamepadStick(right: 0, up: 0), GamepadStick.center),
            (GamepadStick(right: 1, up: -1), GamepadStick(x: 32767, y: -32767)),
            (GamepadStick(right: 2, up: -7), GamepadStick(x: 32767, y: -32767)),
            (GamepadStick(right: .nan, up: .infinity), .center)
        ] {
            #expect(stick == steps)
        }
        #expect(GamepadStick(x: .min, y: .min) == GamepadStick(x: -32767, y: -32767))
        #expect(GamepadStick(right: 1, up: -1).right == 1)
        #expect(GamepadStick(right: 1, up: -1).up == -1)
    }

    @Test("A Host takes the gamepad only from a phone that agreed to bit 36 [control:gamepad-negotiated]")
    func hostNeedsTheFeature() throws {
        let direct = ProtocolFeatureSet(rawValue: 1 << 43)
        let both = ProtocolFeatureSet.v1Baseline.union(direct)
        for input in [DeviceInput.gamepad(.neutral), .gameMouse(.turn(deltaX: 1, deltaY: 1))] {
            let surface = try SurfaceInput(surfaceRevision: 1, event: .device(input))
            let frame = try WireFrame(channel: .input, payload: surface.encode())
            for (host, features) in [
                (both, both),
                (both, .v1Baseline),
                (.v1Baseline, both),
                (both, both.subtracting(.gamepad)),
                (both, ProtocolFeatureSet())
            ] {
                var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: host)
                try machine.completeHandshake(peerID: "phone", inputEnabled: true)
                let hello = HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)
                _ = try machine.handleIncomingFrame(WireFrame(
                    channel: .control,
                    payload: ControlMessage.hello(hello).encode()
                ))
                let required: ProtocolFeatureSet = input == .gamepad(.neutral) ? [.gamepad, direct] : .gamepad
                #expect(((try? machine.handleIncomingFrame(frame)) != nil) == features.intersection(host)
                    .contains(required))
            }
        }
    }
}
