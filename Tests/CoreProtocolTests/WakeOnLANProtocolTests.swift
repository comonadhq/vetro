import CoreProtocol
import Foundation
import Testing

@Suite("Wake-on-LAN Protocol")
struct WakeOnLANProtocolTests {
    @Test("ProtocolFeatureSet allocates bit 11 for wakeOnLAN inside v1Baseline [control:wake-on-lan-protocol]")
    func wakeOnLANFeatureBitAndNegotiation() {
        #expect(ProtocolFeatureSet.wakeOnLAN.rawValue == (UInt64(1) << 11))
        #expect(ProtocolFeatureSet.v1Baseline.contains(.wakeOnLAN))
        #expect((ProtocolFeatureSet.knownMask & ProtocolFeatureSet.wakeOnLAN.rawValue) != 0)

        let olderV11Peer = ProtocolFeatureSet.v1Baseline.subtracting(.wakeOnLAN)
        let negotiated = ProtocolFeatureSet.negotiateFeatures(.v1Baseline, olderV11Peer)
        #expect(!negotiated.contains(.wakeOnLAN))
    }

    @Test("MACAddress parses valid unicast forms and rejects multicast, zero, and malformed inputs")
    func macAddressValidationBoundaries() throws {
        let colon = try MACAddress(parsing: "AA:BB:CC:DD:EE:FF")
        let hyphen = try MACAddress(parsing: "aa-bb-cc-dd-ee-ff")
        #expect(colon == hyphen)
        #expect(colon.canonicalString == "aa:bb:cc:dd:ee:ff")
        #expect(colon.rawBytes == Data([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]))

        let encodedJSON = try JSONEncoder().encode(colon)
        let decodedJSON = try JSONDecoder().decode(MACAddress.self, from: encodedJSON)
        #expect(decodedJSON == colon)

        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "00:00:00:00:00:00") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "ff:ff:ff:ff:ff:ff") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "01:00:5e:00:00:01") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "aa:bb-cc:dd:ee:ff") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "aa:bb:cc:dd:ee") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: " aa:bb:cc:dd:ee:ff") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(parsing: "gg:bb:cc:dd:ee:ff") }
        #expect(throws: ProtocolError.self) { _ = try MACAddress(bytes: Data([0xAA, 0xBB, 0xCC])) }
    }

    @Test("WakeOnLANPacket builds exact 102-byte IEEE 802.3 magic packets and rejects corrupted payloads")
    func magicPacketExactFormatAndParsing() throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let packet = WakeOnLANPacket.buildMagicPacket(for: mac)

        #expect(packet.count == 102)
        #expect(packet.prefix(6) == Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]))
        for repetition in 0 ..< 16 {
            let start = 6 + repetition * 6
            #expect(packet[start ..< (start + 6)] == mac.rawBytes)
        }
        #expect(WakeOnLANPacket.parseMagicPacket(packet) == mac)

        var badSync = packet
        badSync[0] = 0xFE
        #expect(WakeOnLANPacket.parseMagicPacket(badSync) == nil)

        var badRepeat = packet
        badRepeat[6 + 15 * 6] ^= 0x02
        #expect(WakeOnLANPacket.parseMagicPacket(badRepeat) == nil)

        #expect(WakeOnLANPacket.parseMagicPacket(packet.dropLast()) == nil)
    }

    @Test("ControlMessage tag 45 round-trips HostWakeInfo and rejects invalid counts, duplicates, and malformed frames")
    func hostWakeInfoWireCodec() throws {
        let first = try MACAddress(parsing: "02:11:22:33:44:55")
        let second = try MACAddress(parsing: "a4:83:e7:01:02:03")
        let info = try HostWakeInfo(macAddresses: [first, second])
        let encoded = try ControlMessage.hostWakeInfo(info).encode()

        #expect(encoded == Data([45, 2]) + first.rawBytes + second.rawBytes)
        #expect(try ControlMessage.decode(encoded) == .hostWakeInfo(info))

        #expect(throws: ProtocolError.self) { _ = try HostWakeInfo(macAddresses: []) }
        #expect(throws: ProtocolError.self) { _ = try HostWakeInfo(macAddresses: [first, first]) }
        let five = try [
            MACAddress(parsing: "02:00:00:00:00:01"),
            MACAddress(parsing: "02:00:00:00:00:02"),
            MACAddress(parsing: "02:00:00:00:00:03"),
            MACAddress(parsing: "02:00:00:00:00:04"),
            MACAddress(parsing: "02:00:00:00:00:05")
        ]
        #expect(throws: ProtocolError.self) { _ = try HostWakeInfo(macAddresses: five) }

        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([45, 0])) }
        let zeroMACFrame = Data([45, 1, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        let broadcastMACFrame = Data([45, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(zeroMACFrame) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(broadcastMACFrame) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(encoded.dropLast()) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(encoded + Data([0x00])) }
    }

    @Test("SessionStateMachine enforces Host-to-Client direction, post-welcome phase, and wakeOnLAN feature bit")
    func sessionStateMachineGuardsHostWakeInfo() throws {
        let info = try HostWakeInfo(macAddresses: [MACAddress(parsing: "02:aa:bb:cc:dd:ee")])
        let frame = try WireFrame(channel: .control, payload: ControlMessage.hostWakeInfo(info).encode())
        let helloFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)).encode()
        )
        let welcomeModernFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: .v1Baseline)
            ).encode()
        )
        let welcomeLegacyFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(
                    hostName: "Mac",
                    displays: [],
                    inputEnabled: true,
                    features: ProtocolFeatureSet.v1Baseline.subtracting(.wakeOnLAN)
                )
            ).encode()
        )

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "client", inputEnabled: true)
        _ = try host.handleIncomingFrame(helloFrame)
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(frame)
        }

        var clientBeforeWelcome = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientBeforeWelcome.completeHandshake(peerID: "host", inputEnabled: true)
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try clientBeforeWelcome.handleIncomingFrame(frame)
        }

        var clientLegacy = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientLegacy.completeHandshake(peerID: "host", inputEnabled: true)
        _ = try clientLegacy.handleIncomingFrame(welcomeLegacyFrame)
        #expect(throws: ProtocolError.invalidState(expected: "wakeOnLAN", actual: "featureNotNegotiated")) {
            _ = try clientLegacy.handleIncomingFrame(frame)
        }

        var clientModern = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientModern.completeHandshake(peerID: "host", inputEnabled: true)
        _ = try clientModern.handleIncomingFrame(welcomeModernFrame)
        #expect(try clientModern.handleIncomingFrame(frame) == .acceptControl(.hostWakeInfo(info)))
    }
}
