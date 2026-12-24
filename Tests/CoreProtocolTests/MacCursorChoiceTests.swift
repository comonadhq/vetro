import CoreProtocol
import Foundation
import Testing

@Suite("The Client Chooses if the Mac Cursor Is in the Picture")
struct MacCursorChoiceTests {
    @Test("The choice has 1 byte and needs bit 23, a hello and the Client [control:mac-cursor-wire]")
    func choiceKeepsItsWireFormAndDirection() throws {
        #expect(ProtocolFeatureSet.macCursorChoice.rawValue == UInt64(1) << 23)
        for (isShown, byte) in [(false, UInt8(0)), (true, 1)] {
            let encoded = try ControlMessage.setMacCursorShown(isShown).encode()
            #expect(encoded == Data([88, byte]))
            #expect(try ControlMessage.decode(encoded) == .setMacCursorShown(isShown))
        }
        for wrong in [Data([88]), Data([88, 2]), Data([88, 1, 0])] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(wrong) }
        }

        let message = ControlMessage.setMacCursorShown(false)
        let frame = try WireFrame(channel: .control, payload: message.encode())
        var early = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try early.completeHandshake(peerID: "iphone", inputEnabled: true)
        #expect(throws: ProtocolError.self) { _ = try early.handleIncomingFrame(frame) }

        var current = try host(clientFeatures: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptControl(message))
        var older = try host(clientFeatures: .v1Baseline.subtracting(.macCursorChoice))
        #expect(throws: ProtocolError.invalidState(expected: "macCursorChoice", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }

        var client = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: .v1Baseline)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try client.handleIncomingFrame(WireFrame(channel: .control, payload: ControlMessage.welcome(
            WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: .v1Baseline)
        ).encode()))
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try client.handleIncomingFrame(frame)
        }
    }

    private func host(clientFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try machine.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
        ).encode()))
        return machine
    }
}
