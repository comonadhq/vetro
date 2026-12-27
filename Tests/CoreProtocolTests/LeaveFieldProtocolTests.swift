import CoreProtocol
import Foundation
import Testing

@Suite("Leave Field Protocol Tests")
struct LeaveFieldProtocolTests {
    private let leave = ControlMessage.leaveField(.leave(number: 258))
    private let ended = ControlMessage.leaveField(.ended(number: 258, .stillOpen))

    @Test("A request to leave a field and its result keep their bytes and their number [control:leave-field-wire]")
    func messagesKeepTheirBytes() throws {
        let results = zip(LeaveFieldResult.allCases, 1 ... 3).map { result, byte in
            (ControlMessage.leaveField(.ended(number: 258, result)), [110, 2, 0, 0, 1, 2, UInt8(byte)])
        }
        for (message, bytes) in [(leave, [110, 1, 0, 0, 1, 2])] + results {
            #expect(try message.encode() == Data(bytes))
            #expect(try ControlMessage.decode(Data(bytes)) == message)
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(bytes.dropLast())) }
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(bytes + [0])) }
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown leave field message 3")) {
            _ = try ControlMessage.decode(Data([110, 3, 0, 0, 1, 2]))
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown leave field result 4")) {
            _ = try ControlMessage.decode(Data([110, 2, 0, 0, 1, 2, 4]))
        }
    }

    @Test("Only the phone asks, only the Mac answers, and both agreed on bit 31 [control:leave-field-direction]")
    func eachSideSendsItsOwnMessage() throws {
        #expect(ProtocolFeatureSet.leaveField.rawValue == UInt64(1) << 31)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.leaveField))
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.leaveField)
        for (role, own, foreign) in [(SessionRole.host, leave, ended), (.client, ended, leave)] {
            var current = try session(role, .v1Baseline)
            #expect(try current.handleIncomingFrame(frame(own)) == .acceptControl(own))
            #expect(throws: ProtocolError.self) { _ = try current.handleIncomingFrame(frame(foreign)) }
            var before = try session(role, older)
            #expect(throws: ProtocolError.invalidState(expected: "leaveField", actual: "featureNotNegotiated")) {
                _ = try before.handleIncomingFrame(frame(own))
            }
        }
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func session(_ role: SessionRole, _ features: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let greeting: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(frame(greeting))
        return machine
    }
}
