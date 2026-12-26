import CoreProtocol
import Foundation
import Testing

@Suite("Approval Protocol Tests")
struct ApprovalProtocolTests {
    private let requestID = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private let idBytes: [UInt8] = Array(1 ... 16)
    private let nonce = Data(repeating: 0xA5, count: 32)

    @Test("A request, an answer and an end keep their exact bytes [control:approval-wire]")
    func messagesKeepTheirBytes() throws {
        let request = try ControlMessage.approvalRequest(
            ApprovalRequest(id: requestID, nonce: nonce, secondsLeft: 120, subject: .test)
        )
        #expect(try request.encode() == Data([100] + idBytes) + nonce + Data([120, 1]))
        #expect(try ControlMessage.decode(request.encode()) == request)

        for (decision, byte) in [(ApprovalDecision.approved, 1), (.denied, 2)] as [(ApprovalDecision, UInt8)] {
            let answer = try ControlMessage.approvalAnswer(
                ApprovalAnswer(id: requestID, nonce: nonce, decision: decision)
            )
            #expect(try answer.encode() == Data([101] + idBytes) + nonce + Data([byte]))
            #expect(try ControlMessage.decode(answer.encode()) == answer)
        }
    }

    @Test(
        "Each end of a request keeps its byte",
        arguments: [
            (.done, 1), (.denied, 2), (.expired, 3), (.withdrawn, 4), (.changed, 5), (.failed, 6)
        ] as [(ApprovalEnd, UInt8)]
    )
    func endKeepsItsByte(end: ApprovalEnd, byte: UInt8) throws {
        let message = ControlMessage.approvalEnded(id: requestID, end)
        #expect(try message.encode() == Data([102] + idBytes + [byte]))
        #expect(try ControlMessage.decode(message.encode()) == message)
    }

    @Test("A request outside its limits is refused [control:approval-limits]")
    func requestOutsideItsLimitsIsRefused() {
        #expect(throws: ProtocolError.self) {
            _ = try ApprovalRequest(id: requestID, nonce: Data(count: 31), secondsLeft: 120, subject: .test)
        }
        for seconds in [0, 121] as [UInt8] {
            #expect(throws: ProtocolError.valueOutOfRange("approval time out of range")) {
                _ = try ApprovalRequest(id: requestID, nonce: nonce, secondsLeft: seconds, subject: .test)
            }
        }
        #expect(throws: ProtocolError.self) {
            _ = try ApprovalAnswer(id: requestID, nonce: Data(count: 33), decision: .approved)
        }
        let request: [UInt8] = [100] + idBytes + nonce
        let answer: [UInt8] = [101] + idBytes + nonce
        let ended: [UInt8] = [102] + idBytes
        let damaged: [[UInt8]] = [
            request + [120, 0], request + [0, 1], request + [121, 1], answer + [3], ended + [7]
        ]
        for bytes in damaged {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(bytes)) }
        }
    }

    @Test("Only the Mac asks, only the phone answers, and both agreed on bit 26 [control:approval-direction]")
    func directionAndFeature() throws {
        #expect(ProtocolFeatureSet.approvals.rawValue == UInt64(1) << 26)
        let request = try ControlMessage.approvalRequest(
            ApprovalRequest(id: requestID, nonce: nonce, secondsLeft: 30, subject: .test)
        )
        let answer = try ControlMessage.approvalAnswer(
            ApprovalAnswer(id: requestID, nonce: nonce, decision: .approved)
        )
        let ended = ControlMessage.approvalEnded(id: requestID, .done)

        var mac = try host(clientFeatures: .v1Baseline)
        #expect(try mac.handleIncomingFrame(frame(answer)) == .acceptControl(answer))
        for message in [request, ended] {
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try mac.handleIncomingFrame(frame(message))
            }
        }

        var phone = try client(hostFeatures: .v1Baseline)
        #expect(try phone.handleIncomingFrame(frame(request)) == .acceptControl(request))
        #expect(try phone.handleIncomingFrame(frame(ended)) == .acceptControl(ended))
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try phone.handleIncomingFrame(frame(answer))
        }

        var olderPhone = try host(clientFeatures: .v1Baseline.subtracting(.approvals))
        #expect(throws: ProtocolError.invalidState(expected: "approvals", actual: "featureNotNegotiated")) {
            _ = try olderPhone.handleIncomingFrame(frame(answer))
        }
        var olderMac = try client(hostFeatures: .v1Baseline.subtracting(.approvals))
        #expect(throws: ProtocolError.invalidState(expected: "approvals", actual: "featureNotNegotiated")) {
            _ = try olderMac.handleIncomingFrame(frame(request))
        }
        #expect(throws: ProtocolError.invalidState(expected: "approvals", actual: "featureNotNegotiated")) {
            _ = try olderMac.handleIncomingFrame(frame(ended))
        }
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func host(clientFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .host, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try machine.handleIncomingFrame(frame(.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
        )))
        return machine
    }

    private func client(hostFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .client, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try machine.handleIncomingFrame(frame(.welcome(
            WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: hostFeatures)
        )))
        return machine
    }
}
