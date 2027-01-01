import CoreProtocol
import Foundation
import Testing

@Suite("Ask Readiness on the Wire")
struct AskReadinessProtocolTests {
    @Test("The Ask state of the Mac keeps its bytes and refuses a wrong one [control:ask-readiness-bytes]")
    func stateKeepsItsBytes() throws {
        for (isOn, bytes) in [(false, [114, 0]), (true, [114, 1])] as [(Bool, [UInt8])] {
            #expect(try ControlMessage.askReadiness(isOn: isOn).encode() == Data(bytes))
            #expect(try ControlMessage.decode(Data(bytes)) == .askReadiness(isOn: isOn))
        }
        for wrong in [[114], [114, 2], [114, 255], [114, 1, 0]] as [[UInt8]] {
            #expect(throws: ProtocolError.self, "\(wrong)") { _ = try ControlMessage.decode(Data(wrong)) }
        }
    }

    @Test("Only the Mac tells it, after the hello, with bits 29 and 49 [control:ask-readiness-direction]")
    func stateNeedsTheMacAndTheFeature() throws {
        #expect(ProtocolFeatureSet.askReadiness.rawValue == UInt64(1) << 49)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.askReadiness))
        let state = ControlMessage.askReadiness(isOn: false)

        var early = try machine(.client)
        #expect(throws: ProtocolError.self) { _ = try early.handleIncomingFrame(frame(state)) }
        var phone = try agreed(.client, with: .v1Baseline)
        #expect(try phone.handleIncomingFrame(frame(state)) == .acceptControl(state))
        var mac = try agreed(.host, with: .v1Baseline)
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try mac.handleIncomingFrame(frame(state))
        }
        for missing in [ProtocolFeatureSet.ask, .askReadiness] {
            var older = try agreed(.client, with: .v1Baseline.subtracting(missing))
            #expect(throws: ProtocolError.invalidState(expected: "askReadiness", actual: "featureNotNegotiated")) {
                _ = try older.handleIncomingFrame(frame(state))
            }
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
