import CoreProtocol
import Foundation
import Testing

@Suite("Biometric Reconfirm Protocol")
struct BiometricReconfirmProtocolTests {
    @Test("ProtocolFeatureSet allocates bit 48 for biometricReconfirm")
    func featureBitAllocation() {
        #expect(ProtocolFeatureSet.biometricReconfirm.rawValue == (UInt64(1) << 48))
        #expect(ProtocolFeatureSet.v1Baseline.contains(.biometricReconfirm))
    }

    @Test("All BiometricReconfirmMessage variants round-trip cleanly")
    func roundTripAllVariants() throws {
        let requestID = try #require(UUID(uuidString: "12345678-1234-4321-8123-1234567890ab"))
        var cases: [ControlMessage] = [
            .biometricReconfirm(.request(requestID: requestID)),
            .biometricReconfirm(.cancel(requestID: requestID))
        ]
        for status in BiometricReconfirmStatus.allCases {
            cases.append(.biometricReconfirm(.result(requestID: requestID, status: status)))
        }
        for message in cases {
            let encoded = try message.encode()
            #expect(encoded.first == 113)
            let decoded = try ControlMessage.decode(encoded)
            #expect(decoded == message)
        }
    }

    @Test("Malformed BiometricReconfirmMessage wire bytes fail closed")
    func rejectsMalformedWireBytes() throws {
        let requestID = UUID()
        let requestWire = try ControlMessage.biometricReconfirm(.request(requestID: requestID)).encode()
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(requestWire + Data([0x00]))
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(requestWire.dropLast())
        }
        var badKind = requestWire
        badKind[1] = 0x7F
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(badKind)
        }
        var badStatus = try ControlMessage.biometricReconfirm(.result(requestID: requestID, status: .approved)).encode()
        badStatus[badStatus.count - 1] = 0x7F
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(badStatus)
        }
    }

    @Test("SessionStateMachine enforces direction and feature negotiation for biometricReconfirm")
    func enforcesDirectionAndFeatureGate() throws {
        let requestID = UUID()
        let request = ControlMessage.biometricReconfirm(.request(requestID: requestID))
        let cancel = ControlMessage.biometricReconfirm(.cancel(requestID: requestID))
        let result = ControlMessage.biometricReconfirm(.result(requestID: requestID, status: .approved))

        var host = try negotiatedStateMachine(role: .host, features: .v1Baseline)
        var client = try negotiatedStateMachine(role: .client, features: .v1Baseline)
        #expect(try receive(request, on: &host) == .acceptControl(request))
        #expect(try receive(cancel, on: &host) == .acceptControl(cancel))
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try receive(result, on: &host)
        }
        #expect(try receive(result, on: &client) == .acceptControl(result))
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try receive(request, on: &client)
        }
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try receive(cancel, on: &client)
        }

        let withoutFeature = ProtocolFeatureSet.v1Baseline.subtracting(.biometricReconfirm)
        var unnegotiatedHost = try negotiatedStateMachine(role: .host, features: withoutFeature)
        #expect(throws: ProtocolError.invalidState(expected: "biometricReconfirm", actual: "featureNotNegotiated")) {
            _ = try receive(request, on: &unnegotiatedHost)
        }
    }

    private func receive(
        _ message: ControlMessage,
        on machine: inout SessionStateMachine
    ) throws -> SessionAction {
        try machine.handleIncomingFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    private func negotiatedStateMachine(
        role: SessionRole,
        features: ProtocolFeatureSet
    ) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true, localFeatures: features)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        switch role {
        case .host:
            _ = try receive(.hello(HelloPayload(
                deviceName: "iPhone",
                supportsHEVC: true,
                features: features
            )), on: &machine)
        case .client:
            _ = try receive(.welcome(WelcomePayload(
                hostName: "Mac",
                displays: [],
                inputEnabled: true,
                features: features
            )), on: &machine)
        }
        return machine
    }
}
