import CoreProtocol
import Foundation
import Testing

@Suite("Input Block Reason Protocol Tests")
struct InputBlockReasonTests {
    @Test(
        "Each input block reason keeps its wire byte, and byte 0 means open input [control:input-block-wire]",
        arguments: [
            (nil, 0),
            (.viewOnly, 1),
            (.accessibilityMissing, 2),
            (.screenRecordingMissing, 3),
            (.screenLocked, 4),
            (.passwordField, 5),
            (.sharingStopped, 6)
        ] as [(InputBlockReason?, UInt8)]
    )
    func reasonKeepsItsWireByte(reason: InputBlockReason?, byte: UInt8) throws {
        let encoded = try ControlMessage.inputBlock(reason).encode()

        #expect(encoded == Data([51, byte]))
        #expect(try ControlMessage.decode(encoded) == .inputBlock(reason))
    }

    @Test("An unknown reason byte is refused")
    func unknownReasonIsRefused() {
        #expect(throws: ProtocolError.valueOutOfRange("unknown input block reason 7")) {
            _ = try ControlMessage.decode(Data([51, 7]))
        }
    }

    @Test("Only a Host that agreed on bit 13 can send an input block reason")
    func reasonNeedsTheAgreedFeatureAndTheHostDirection() throws {
        #expect(ProtocolFeatureSet.inputBlockReasons.rawValue == UInt64(1) << 13)
        let message = ControlMessage.inputBlock(.passwordField)
        let frame = try WireFrame(channel: .control, payload: message.encode())

        var current = try client(hostFeatures: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptControl(message))

        var older = try client(hostFeatures: .v1Baseline.subtracting(.inputBlockReasons))
        #expect(throws: ProtocolError.invalidState(expected: "inputBlockReasons", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try host.handleIncomingFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)).encode()
        ))
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(frame)
        }
    }

    private func client(hostFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .client, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try machine.handleIncomingFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: hostFeatures)
            ).encode()
        ))
        return machine
    }
}
