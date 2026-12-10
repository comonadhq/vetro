import CoreProtocol
import Foundation
import Testing

@Suite("Protocol v11 Version Gate and Feature Set Negotiation")
struct ProtocolFeatureNegotiationTests {
    @Test("Protocol v11 rejects v10 wire frames and malformed v11 feature payloads [control:proto-v11-version-gate]")
    func protocolV11RejectsV10WireFramesAndMalformedPayloads() throws {
        #expect(ControlMessage.currentProtocolVersion == 11)

        let rawV10Hello = makeRawLegacyHelloBytes(version: 10, deviceName: "Legacy iPhone", supportsHEVC: true)
        #expect(throws: ProtocolError.unsupportedProtocolVersion(10)) {
            _ = try ControlMessage.decode(rawV10Hello)
        }

        let rawV10Welcome = makeRawLegacyWelcomeBytes(version: 10, hostName: "Legacy Mac", inputEnabled: true)
        #expect(throws: ProtocolError.unsupportedProtocolVersion(10)) {
            _ = try ControlMessage.decode(rawV10Welcome)
        }

        let helloMissingFeatures = makeRawLegacyHelloBytes(version: 11, deviceName: "iPhone", supportsHEVC: true)
        #expect(throws: ProtocolError.truncatedFrame) {
            _ = try ControlMessage.decode(helloMissingFeatures)
        }

        let welcomeMissingFeatures = makeRawLegacyWelcomeBytes(version: 11, hostName: "Mac", inputEnabled: true)
        #expect(throws: ProtocolError.truncatedFrame) {
            _ = try ControlMessage.decode(welcomeMissingFeatures)
        }

        let validHello = try ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        #expect(throws: ProtocolError.truncatedFrame) {
            _ = try ControlMessage.decode(Data(validHello.dropLast()))
        }
        var extraHello = validHello
        extraHello.append(0x00)
        #expect(throws: ProtocolError.trailingBytes(1)) {
            _ = try ControlMessage.decode(extraHello)
        }

        let validWelcome = try ControlMessage.welcome(
            WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: .v1Baseline)
        ).encode()
        #expect(throws: ProtocolError.truncatedFrame) {
            _ = try ControlMessage.decode(Data(validWelcome.dropLast()))
        }
        var extraWelcome = validWelcome
        extraWelcome.append(0x00)
        #expect(throws: ProtocolError.trailingBytes(1)) {
            _ = try ControlMessage.decode(extraWelcome)
        }
    }

    @Test(
        "Hello and Welcome round-trip known and unknown future feature bits [control:proto-feature-negotiation]",
        arguments: [
            ProtocolFeatureSet([]),
            ProtocolFeatureSet.v1Baseline,
            ProtocolFeatureSet.virtualDisplay,
            ProtocolFeatureSet(rawValue: ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 9)),
            ProtocolFeatureSet(rawValue: (UInt64(1) << 42) | (UInt64(1) << 63)),
            ProtocolFeatureSet(rawValue: UInt64.max)
        ]
    )
    func helloAndWelcomeRoundTripFeatureMasks(features: ProtocolFeatureSet) throws {
        let hello = ControlMessage.hello(
            HelloPayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                deviceName: "iPad Pro",
                supportsHEVC: false,
                features: features
            )
        )
        let encodedHello = try hello.encode()
        #expect(try ControlMessage.decode(encodedHello) == hello)

        let display = DisplayDescriptor(id: 7, name: "Studio", width: 2560, height: 1440, scaleFactor: 2)
        let welcome = ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Studio Mac",
                displays: [display],
                inputEnabled: true,
                features: features
            )
        )
        let encodedWelcome = try welcome.encode()
        #expect(try ControlMessage.decode(encodedWelcome) == welcome)
    }

    @Test(
        "ProtocolFeatureSet.negotiateFeatures satisfies intersection laws [control:proto-feature-negotiation]",
        arguments: [
            (UInt64(0), ProtocolFeatureSet.v1Baseline.rawValue, UInt64.max),
            (
                ProtocolFeatureSet.v1Baseline.rawValue,
                ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 9),
                ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 42)
            ),
            (
                ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 12) | (UInt64(1) << 63),
                ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 12),
                ProtocolFeatureSet([.virtualDisplay, .hostCare]).rawValue | (UInt64(1) << 12)
            )
        ]
    )
    func negotiateFeaturesSatisfiesAlgebraicLaws(rawA: UInt64, rawB: UInt64, rawC: UInt64) {
        let a = ProtocolFeatureSet(rawValue: rawA)
        let b = ProtocolFeatureSet(rawValue: rawB)
        let c = ProtocolFeatureSet(rawValue: rawC)
        let all = ProtocolFeatureSet(rawValue: UInt64.max)

        let ab = ProtocolFeatureSet.negotiateFeatures(a, b)
        let ba = ProtocolFeatureSet.negotiateFeatures(b, a)
        #expect(ab == ba)
        #expect(ab.isSubset(of: a))
        #expect(ab.isSubset(of: b))

        let left = ProtocolFeatureSet.negotiateFeatures(ab, c)
        let right = ProtocolFeatureSet.negotiateFeatures(a, ProtocolFeatureSet.negotiateFeatures(b, c))
        #expect(left == right)

        #expect(ProtocolFeatureSet.negotiateFeatures(a, a) == a)
        #expect(ProtocolFeatureSet.negotiateFeatures(a, all) == a)
        #expect(ProtocolFeatureSet.negotiateFeatures(a, []).isEmpty)
    }

    @Test("Known and unknown feature bit helpers classify v1 baseline cleanly")
    func knownAndUnknownFeatureBitClassification() {
        let futureBit = ProtocolFeatureSet(rawValue: UInt64(1) << 17)
        let sparkleHost = ProtocolFeatureSet.v1Baseline.union(futureBit)
        #expect(sparkleHost.knownFeatures == .v1Baseline)
        #expect(sparkleHost.unknownBits == futureBit.rawValue)

        let negotiatedWithV1Client = ProtocolFeatureSet.negotiateFeatures(sparkleHost, .v1Baseline)
        #expect(negotiatedWithV1Client == .v1Baseline)
        #expect(negotiatedWithV1Client.unknownBits == 0)

        let upgradedClient = ProtocolFeatureSet.v1Baseline.union(futureBit)
        #expect(ProtocolFeatureSet.negotiateFeatures(sparkleHost, upgradedClient) == sparkleHost)
    }

    @Test("SessionStateMachine negotiates features once per Session and clears them on close or revocation")
    func sessionStateMachineNegotiatesOnceAndClearsOnClose() throws {
        let futureHostBit = ProtocolFeatureSet(rawValue: UInt64(1) << 10)
        let sharedFutureBit = ProtocolFeatureSet(rawValue: UInt64(1) << 11)
        let hostFeatures = ProtocolFeatureSet.v1Baseline.union(futureHostBit).union(sharedFutureBit)
        let clientFeatures = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)
        let expected = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)

        var host = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: hostFeatures)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        #expect(host.peerFeatures == nil)
        #expect(host.negotiatedFeatures == nil)

        let helloFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
            ).encode()
        )
        _ = try host.handleIncomingFrame(helloFrame)
        #expect(host.peerFeatures == clientFeatures)
        #expect(host.negotiatedFeatures == expected)

        let secondHello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: [])
            ).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "awaitingNegotiation", actual: "negotiated")) {
            _ = try host.handleIncomingFrame(secondHello)
        }
        #expect(host.peerFeatures == clientFeatures)
        #expect(host.negotiatedFeatures == expected)

        let revoke = try WireFrame(
            channel: .control,
            payload: ControlMessage.revokeSession(reason: .peerRevoked).encode()
        )
        #expect(try host.handleIncomingFrame(revoke) == .terminate(reason: .peerRevoked))
        #expect(host.peerFeatures == nil)
        #expect(host.negotiatedFeatures == nil)

        var client = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: clientFeatures)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
        let welcomeFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: hostFeatures)
            ).encode()
        )
        _ = try client.handleIncomingFrame(welcomeFrame)
        #expect(client.peerFeatures == hostFeatures)
        #expect(client.negotiatedFeatures == expected)

        #expect(throws: ProtocolError.invalidState(expected: "awaitingNegotiation", actual: "negotiated")) {
            _ = try client.handleIncomingFrame(welcomeFrame)
        }
        client.close(reason: "done")
        #expect(client.peerFeatures == nil)
        #expect(client.negotiatedFeatures == nil)
    }

    private func makeRawLegacyHelloBytes(version: UInt16, deviceName: String, supportsHEVC: Bool) -> Data {
        let nameBytes = Data(deviceName.utf8)
        var data = Data()
        data.append(1)
        data.append(UInt8(version >> 8))
        data.append(UInt8(version & 0xFF))
        data.append(UInt8(nameBytes.count >> 8))
        data.append(UInt8(nameBytes.count & 0xFF))
        data.append(nameBytes)
        data.append(supportsHEVC ? 1 : 0)
        return data
    }

    private func makeRawLegacyWelcomeBytes(version: UInt16, hostName: String, inputEnabled: Bool) -> Data {
        let nameBytes = Data(hostName.utf8)
        var data = Data()
        data.append(2)
        data.append(UInt8(version >> 8))
        data.append(UInt8(version & 0xFF))
        data.append(UInt8(nameBytes.count >> 8))
        data.append(UInt8(nameBytes.count & 0xFF))
        data.append(nameBytes)
        data.append(inputEnabled ? 1 : 0)
        data.append(0)
        return data
    }
}
