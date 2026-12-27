import CoreProtocol
import Foundation
import Testing

@Suite("The Side Buttons of a Mouse on the Wire")
struct MouseSideButtonTests {
    @Test("The side buttons are bytes 3 and 4 of tag 2, and byte 5 fails [control:mouse-side-wire]")
    func sideButtonsKeepTheirBytes() throws {
        #expect(ProtocolFeatureSet.mouseSideButtons.rawValue == UInt64(1) << 33)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.mouseSideButtons))
        for (button, byte) in [(MouseButton.back, UInt8(3)), (.forward, 4)] {
            let press = InputEvent.pointerButton(button: button, isDown: true, normalizedX: 0, normalizedY: 0)
            #expect(try press.encode() == Data([2, byte, 1, 0, 0, 0, 0, 0, 0, 0, 0]))
            #expect(try InputEvent.decode(press.encode()) == press)
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown mouse button 5")) {
            _ = try InputEvent.decode(Data([2, 5, 1, 0, 0, 0, 0, 0, 0, 0, 0]))
        }
    }

    @Test("A Host takes a new input only from a phone that agreed to its bit [control:mouse-side-negotiated]")
    func hostNeedsTheFeature() throws {
        let presses = MouseButton.allCases.map { button in
            (
                InputEvent.pointerButton(button: button, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                [.back, .forward].contains(button)
            )
        }
        for (event, isNew) in presses + [(.typedText("a"), true)] {
            let input = try SurfaceInput(surfaceRevision: 1, event: event)
            let frame = try WireFrame(channel: .input, payload: input.encode())

            var current = try host(clientFeatures: .v1Baseline)
            #expect(try current.handleIncomingFrame(frame) == .acceptInput(input))

            var older = try host(clientFeatures: .v1Baseline.subtracting([.mouseSideButtons, .textEntry]))
            if isNew {
                #expect(throws: ProtocolError.invalidState(expected: "inputFeature", actual: "featureNotNegotiated")) {
                    _ = try older.handleIncomingFrame(frame)
                }
            } else {
                #expect(try older.handleIncomingFrame(frame) == .acceptInput(input))
            }
        }
    }

    private func host(clientFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try machine.completeHandshake(peerID: "ipad", inputEnabled: true)
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: ControlMessage.hello(
            HelloPayload(deviceName: "iPad", supportsHEVC: true, features: clientFeatures)
        ).encode()))
        return machine
    }
}
