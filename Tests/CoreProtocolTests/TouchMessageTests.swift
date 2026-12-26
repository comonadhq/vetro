import CoreProtocol
import Foundation
import Testing

@Suite("The Phone Asks What Is Under the Finger")
struct TouchMessageTests {
    @Test("Each message keeps its bytes, its direction and its bit [control:touch-wire]")
    func messagesKeepTheirWireForm() throws {
        #expect(ProtocolFeatureSet.touchContent.rawValue == UInt64(1) << 38)
        let question = try PointQuestion(number: 7, surfaceRevision: 3, normalizedX: 0.5, normalizedY: 1)
        let rows: [(ControlMessage, Data)] = [
            (.touch(.kindQuestion(question)), Data(
                [160, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 3, 0x3F, 0, 0, 0, 0x3F, 0x80, 0, 0]
            )),
            (.touch(.kindAnswer(number: 7, .handle)), Data([161, 0, 0, 0, 7, 4])),
            (.touch(.newClick), Data([162]))
        ]
        for (message, bytes) in rows {
            #expect(try message.encode() == bytes)
            #expect(try ControlMessage.decode(bytes) == message)
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(bytes + Data([0])) }
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(bytes.dropLast()) }
        }
        #expect(PointKind.allCases.map(\.rawValue) == [0, 1, 2, 3, 4, 5])
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([161, 0, 0, 0, 7, 6])) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([161, 0, 0, 0, 0, 1])) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([163])) }
    }

    @Test(
        "A question needs a number, a surface and a point inside the picture [control:touch-question-range]",
        arguments: [
            (UInt32(0), UInt64(1), Float(0.5), Float(0.5)),
            (1, 0, 0.5, 0.5),
            (1, 1, -0.01, 0.5),
            (1, 1, 0.5, 1.01),
            (1, 1, .nan, 0.5),
            (1, 1, 0.5, .infinity)
        ]
    )
    func wrongQuestionIsRefused(number: UInt32, surface: UInt64, x: Float, y: Float) {
        #expect(throws: ProtocolError.self) {
            _ = try PointQuestion(number: number, surfaceRevision: surface, normalizedX: x, normalizedY: y)
        }
        var writer = BinaryWriter()
        writer.writeUInt8(160)
        writer.writeUInt32(number)
        writer.writeUInt64(surface)
        writer.writeFloat(x)
        writer.writeFloat(y)
        let bytes = writer.data
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(bytes) }
    }

    @Test("Only the phone asks, only the Mac answers, and both need the bit [control:touch-direction]")
    func directionAndBitHold() throws {
        let question = try ControlMessage.touch(.kindQuestion(
            PointQuestion(number: 1, surfaceRevision: 1, normalizedX: 0, normalizedY: 0)
        ))
        let answer = ControlMessage.touch(.kindAnswer(number: 1, .page))
        for message in [question, .touch(.newClick)] {
            #expect(try result(of: message, at: .host) == .acceptControl(message))
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try result(of: message, at: .client)
            }
        }
        #expect(try result(of: answer, at: .client) == .acceptControl(answer))
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try result(of: answer, at: .host)
        }
        #expect(throws: ProtocolError.invalidState(expected: "touchContent", actual: "featureNotNegotiated")) {
            _ = try result(of: question, at: .host, peer: [])
        }
        #expect(throws: ProtocolError.self) { _ = try result(of: question, at: .host, saysHello: false) }
    }

    private func result(
        of message: ControlMessage,
        at role: SessionRole,
        peer: ProtocolFeatureSet = .touchContent,
        saysHello: Bool = true
    ) throws -> SessionAction {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true, localFeatures: .touchContent)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        if saysHello {
            let first: ControlMessage = role == .host
                ? .hello(HelloPayload(deviceName: "iPad", supportsHEVC: true, features: peer))
                : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: peer))
            _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: first.encode()))
        }
        return try machine.handleIncomingFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
