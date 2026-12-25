import CoreProtocol
import Foundation
import Testing

@Suite("Only This Display on the Wire")
struct OnlyThisDisplayProtocolTests {
    private let request = ControlMessage.setOnlyThisDisplay(requestID: UUID(), isOn: true)
    private let state = ControlMessage.onlyThisDisplayState(isOn: true)

    @Test("Each message keeps its bytes and refuses a wrong one [control:only-display-bytes]")
    func messagesKeepTheirBytes() throws {
        let id = try #require(UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF"))
        let idBytes: [UInt8] = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77]
            + [0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        for (isOn, byte) in [(false, UInt8(0)), (true, 1)] {
            let request = ControlMessage.setOnlyThisDisplay(requestID: id, isOn: isOn)
            let state = ControlMessage.onlyThisDisplayState(isOn: isOn)
            #expect(try request.encode() == Data([89] + idBytes + [byte]))
            #expect(try state.encode() == Data([90, byte]))
            #expect(try ControlMessage.decode(request.encode()) == request)
            #expect(try ControlMessage.decode(state.encode()) == state)
        }
        for wrong in [[90], [90, 2], [90, 1, 0], [89, 1], [89] + idBytes, [89] + idBytes + [2]] as [[UInt8]] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(wrong)) }
        }
    }

    @Test("Each message needs bit 32, a hello and its direction [control:only-display-direction]")
    func messagesNeedTheFeatureAndTheDirection() throws {
        #expect(ProtocolFeatureSet.onlyThisDisplay.rawValue == UInt64(1) << 32)
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.onlyThisDisplay)
        let refused = ProtocolError.invalidState(expected: "onlyThisDisplay", actual: "featureNotNegotiated")
        for (role, message, other) in [(SessionRole.host, request, state), (.client, state, request)] {
            var early = try machine(role)
            #expect(throws: ProtocolError.self) { _ = try early.handleIncomingFrame(frame(message)) }
            var current = try agreed(role, with: .v1Baseline)
            #expect(try current.handleIncomingFrame(frame(message)) == .acceptControl(message))
            #expect(throws: ProtocolError.self) { _ = try current.handleIncomingFrame(frame(other)) }
            var withOlderPeer = try agreed(role, with: older)
            #expect(throws: refused) { _ = try withOlderPeer.handleIncomingFrame(frame(message)) }
        }
    }

    private func machine(_ role: SessionRole) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true, localFeatures: .v1Baseline)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        return machine
    }

    private func agreed(_ role: SessionRole, with features: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = try machine(role)
        let first: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(frame(first))
        return machine
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }
}
