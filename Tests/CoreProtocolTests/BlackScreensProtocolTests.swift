import CoreProtocol
import Foundation
import Testing

@Suite("Black Screens on the Wire")
struct BlackScreensProtocolTests {
    private let set = ControlMessage.blackScreens(.set(requestID: UUID(), isOn: true))
    private let state = ControlMessage.blackScreens(.state(isOn: true))
    private let refused = ControlMessage.blackScreens(.refused(requestID: UUID(), .noScreen))

    @Test("Each message keeps its bytes and refuses a wrong one [control:black-screens-bytes]")
    func messagesKeepTheirBytes() throws {
        let id = try #require(UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF"))
        let idBytes: [UInt8] = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77]
            + [0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        let rows: [(BlackScreensMessage, [UInt8])] = [
            (.set(requestID: id, isOn: false), [65, 1] + idBytes + [0]),
            (.set(requestID: id, isOn: true), [65, 1] + idBytes + [1]),
            (.state(isOn: false), [65, 2, 0]),
            (.state(isOn: true), [65, 2, 1]),
            (.refused(requestID: id, .noControl), [65, 3] + idBytes + [1]),
            (.refused(requestID: id, .sharingStopped), [65, 3] + idBytes + [2]),
            (.refused(requestID: id, .noScreen), [65, 3] + idBytes + [3]),
            (.refused(requestID: id, .screensStillShow), [65, 3] + idBytes + [4])
        ]
        for (message, bytes) in rows {
            #expect(try ControlMessage.blackScreens(message).encode() == Data(bytes))
            #expect(try ControlMessage.decode(Data(bytes)) == .blackScreens(message))
        }
        let wrongs: [[UInt8]] = [
            [65], [65, 0], [65, 4], [65, 2], [65, 2, 2], [65, 2, 1, 0], [65, 1, 1], [65, 1] + idBytes,
            [65, 1] + idBytes + [2], [65, 3] + idBytes, [65, 3] + idBytes + [0], [65, 3] + idBytes + [5]
        ]
        for wrong in wrongs {
            #expect(throws: ProtocolError.self, "\(wrong)") { _ = try ControlMessage.decode(Data(wrong)) }
        }
    }

    @Test("Each message needs bit 20, a hello and its direction [control:black-screens-direction]")
    func messagesNeedTheFeatureAndTheDirection() throws {
        #expect(ProtocolFeatureSet.blackScreens.rawValue == UInt64(1) << 20)
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.blackScreens)
        let notAgreed = ProtocolError.invalidState(expected: "blackScreens", actual: "featureNotNegotiated")
        for (role, message) in [(SessionRole.host, set), (.client, state), (.client, refused)] {
            let others = role == .host ? [state, refused] : [set]
            var early = try machine(role)
            #expect(throws: ProtocolError.self) { _ = try early.handleIncomingFrame(frame(message)) }
            var current = try agreed(role, with: .v1Baseline)
            #expect(try current.handleIncomingFrame(frame(message)) == .acceptControl(message))
            for other in others {
                #expect(throws: ProtocolError.self) { _ = try current.handleIncomingFrame(frame(other)) }
            }
            var withOlderPeer = try agreed(role, with: older)
            #expect(throws: notAgreed) { _ = try withOlderPeer.handleIncomingFrame(frame(message)) }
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
