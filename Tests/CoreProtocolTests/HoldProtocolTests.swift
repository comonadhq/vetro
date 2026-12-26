import CoreProtocol
import Foundation
import Testing

@Suite("The sign of a held input on the wire")
struct HoldProtocolTests {
    @Test("The sign keeps its bytes, and only a phone with bit 36 can send it [control:hold-wire]")
    func signKeepsItsBytes() throws {
        for (isHolding, bytes) in [(true, [UInt8(143), 1]), (false, [143, 0])] {
            #expect(try ControlMessage.device(.holding(isHolding)).encode() == Data(bytes))
            #expect(try ControlMessage.decode(Data(bytes)) == .device(.holding(isHolding)))
        }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([143, 2])) }
        #expect(try ControlMessage.device(.letGo).encode() == Data([144]))
        #expect(try ControlMessage.decode(Data([144])) == .device(.letGo))

        let sign = try WireFrame(channel: .control, payload: ControlMessage.device(.holding(true)).encode())
        let answer = try WireFrame(channel: .control, payload: ControlMessage.device(.letGo).encode())
        for features in [ProtocolFeatureSet.v1Baseline, .v1Baseline.subtracting(.gamepad)] {
            var machine = SessionStateMachine(role: .host, requiresNegotiation: true)
            try machine.completeHandshake(peerID: "phone", inputEnabled: true)
            let hello = HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)
            _ = try machine.handleIncomingFrame(WireFrame(
                channel: .control,
                payload: ControlMessage.hello(hello).encode()
            ))
            #expect(((try? machine.handleIncomingFrame(sign)) != nil) == features.contains(.gamepad))
            #expect(throws: ProtocolError.self) { _ = try machine.handleIncomingFrame(answer) }
        }
        var phone = SessionStateMachine(role: .client, requiresNegotiation: false)
        try phone.completeHandshake(peerID: "mac", inputEnabled: true)
        #expect(throws: ProtocolError.self) { _ = try phone.handleIncomingFrame(sign) }
    }
}
