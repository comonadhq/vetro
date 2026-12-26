import CoreProtocol
import Foundation
import Testing

@Suite("Two Fingers for the iPhone Simulator on the Wire")
struct SimulatorFingersProtocolTests {
    private static let fingers = SimulatorFingers(first: TouchPoint(x: 0, y: 1), second: TouchPoint(x: 1, y: 0))

    @Test("Two fingers are tag 21 with 4 numbers, and a lift is 1 byte [control:sim-fingers-wire]")
    func fingersKeepTheirBytes() throws {
        #expect(ProtocolFeatureSet.simulatorFingers.rawValue == UInt64(1) << 34)
        let one: [UInt8] = [0x3F, 0x80, 0, 0]
        let zero: [UInt8] = [0, 0, 0, 0]
        let down = InputEvent.device(.simulatorFingers(Self.fingers))
        #expect(try down.encode() == Data([21, 1] + zero + one + one + zero))
        #expect(try InputEvent.device(.simulatorFingers(nil)).encode() == Data([21, 0]))
        for event in [down, .device(.simulatorFingers(nil))] {
            #expect(try InputEvent.decode(event.encode()) == event)
        }
        let outside: [UInt8] = [0x3F, 0x80, 0, 1]
        for wrong in [[21], [21, 2], [21, 0, 0], [21, 1] + zero + one + one, [21, 1] + outside + one + one + zero] {
            #expect(throws: ProtocolError.self) { _ = try InputEvent.decode(Data(wrong)) }
        }
        let late = SimulatorFingers(first: TouchPoint(x: 0.5, y: 0.5), second: TouchPoint(x: 1.5, y: 0.5))
        #expect(throws: ProtocolError.self) { _ = try InputEvent.device(.simulatorFingers(late)).encode() }
    }

    @Test("The state of the Simulator is tag 140, and only the Host sends it [control:sim-state-wire]")
    func stateKeepsItsBytesAndDirection() throws {
        for (state, byte) in [(SimulatorState.notInFront, UInt8(0)), (.ready, 1), (.needsNewerXcode, 2)] {
            let message = ControlMessage.device(.simulatorState(state))
            #expect(try message.encode() == Data([140, byte]))
            #expect(try ControlMessage.decode(Data([140, byte])) == message)
        }
        for wrong in [Data([140]), Data([140, 3]), Data([140, 1, 0])] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(wrong) }
        }
        let message = ControlMessage.device(.simulatorState(.ready))
        let frame = try WireFrame(channel: .control, payload: message.encode())
        var client = try machine(.client, peer: .v1Baseline)
        #expect(try client.handleIncomingFrame(frame) == .acceptControl(message))
        var older = try machine(.client, peer: .v1Baseline.subtracting(.simulatorFingers))
        #expect(throws: ProtocolError.invalidState(expected: "simulatorFingers", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }
        var host = try machine(.host, peer: .v1Baseline)
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(frame)
        }
    }

    @Test("A Host takes two fingers only from a phone that agreed to bit 34 [control:sim-fingers-negotiated]")
    func hostNeedsTheFeature() throws {
        let input = try SurfaceInput(surfaceRevision: 1, event: .device(.simulatorFingers(Self.fingers)))
        let frame = try WireFrame(channel: .input, payload: input.encode())
        var current = try machine(.host, peer: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptInput(input))
        var older = try machine(.host, peer: .v1Baseline.subtracting(.simulatorFingers))
        #expect(throws: ProtocolError.invalidState(expected: "inputFeature", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }
    }

    private func machine(_ role: SessionRole, peer: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true, localFeatures: .v1Baseline)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let first = role == .host
            ? ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: peer))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: peer))
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: first.encode()))
        return machine
    }
}
