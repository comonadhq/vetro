import CoreProtocol
import Foundation
import Testing

@Suite("Protocol v9 Power, Resources, and Typed Revoke Codec Tests")
struct PowerAndResourcesProtocolTests {
    @Test("Protocol v9 tags 28-32 round-trip and reject invalid bytes [control:wire-b14-s1-v9]")
    func powerAndResourceMessagesRoundTripAndRejectMalformedBytes() throws {
        let requestID = UUID()
        let laptopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 482,
            memoryUsedBytes: 12_000_000_000,
            memoryAvailableBytes: 20_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 250_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 72000,
            battery: HostBatteryState(percent: 91, isCharging: true)
        )
        let desktopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 125,
            memoryUsedBytes: 8_000_000_000,
            memoryAvailableBytes: 24_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 600_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 9000,
            battery: nil
        )
        let cases: [(UInt8, ControlMessage)] = [
            (28, .lockMac(requestID: requestID)),
            (29, .sleepMac(requestID: requestID)),
            (30, .powerActionResult(PowerActionResult(requestID: requestID, action: .lock, status: .done))),
            (30, .powerActionResult(PowerActionResult(requestID: requestID, action: .sleep, status: .refusedViewOnly))),
            (31, .setResourceWatch(enabled: true)),
            (31, .setResourceWatch(enabled: false)),
            (32, .resourceSnapshot(laptopSnapshot)),
            (32, .resourceSnapshot(desktopSnapshot))
        ]

        for (expectedTag, message) in cases {
            let encoded = try message.encode()
            #expect(encoded.first == expectedTag)
            #expect(try ControlMessage.decode(encoded) == message)

            let truncated = encoded.dropLast()
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(Data(truncated))
            }

            var withTrailing = encoded
            withTrailing.append(0x00)
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(withTrailing)
            }
        }
    }

    @Test("Typed revokeSession codes round-trip with 0 free text [control:revoke-reason-codes]")
    func revokeSessionReasonCodesRoundTripAndRejectUnknownValues() throws {
        for reason in RevokeSessionReason.allCases {
            let encoded = try ControlMessage.revokeSession(reason: reason).encode()
            #expect(encoded == Data([10, reason.rawValue]))
            #expect(try ControlMessage.decode(encoded) == .revokeSession(reason: reason))
        }

        for unknown in [UInt8(0), 8, 99, 255] {
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(Data([10, unknown]))
            }
        }

        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(Data([10, 1, 0x41]))
        }
    }

    @Test("Only a Client with bit 22 gets and accepts the quit reason [control:quit-reason-wire]")
    func quitReasonNeedsItsFeature() throws {
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.quitReason)
        #expect(ProtocolFeatureSet.quitReason.rawValue == UInt64(1) << 22)
        #expect(RevokeSessionReason.hostQuit.wireReason(for: .v1Baseline) == .hostQuit)
        #expect(RevokeSessionReason.hostQuit.wireReason(for: older) == .hostStopped)
        #expect(RevokeSessionReason.hostQuit.wireReason(for: nil) == .hostStopped)

        let quit = try WireFrame(channel: .control, payload: ControlMessage.revokeSession(reason: .hostQuit).encode())
        var client = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: .v1Baseline)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try client.handleIncomingFrame(quit)
        }
        var olderSession = client
        _ = try olderSession.handleIncomingFrame(welcome(features: older))
        #expect(throws: ProtocolError.invalidState(expected: "quitReason", actual: "featureNotNegotiated")) {
            _ = try olderSession.handleIncomingFrame(quit)
        }
        _ = try client.handleIncomingFrame(welcome(features: .v1Baseline))
        #expect(try client.handleIncomingFrame(quit) == .terminate(reason: .hostQuit))
    }

    private func welcome(features: ProtocolFeatureSet) throws -> WireFrame {
        try WireFrame(channel: .control, payload: ControlMessage.welcome(
            WelcomePayload(hostName: "Studio Mac", displays: [], inputEnabled: true, features: features)
        ).encode())
    }

    @Test("HostResourceSnapshot rejects out-of-range CPU, memory, disk, and battery fields")
    func resourceSnapshotValidationRejectsOutOfRangeValues() {
        #expect(throws: ProtocolError.self) {
            _ = try HostBatteryState(percent: 101, isCharging: false)
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostResourceSnapshot(
                cpuUsagePermille: 1001,
                memoryUsedBytes: 1,
                memoryAvailableBytes: 1,
                memoryTotalBytes: 2,
                diskAvailableBytes: 1,
                diskTotalBytes: 2,
                uptimeSeconds: 10,
                battery: nil
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostResourceSnapshot(
                cpuUsagePermille: 100,
                memoryUsedBytes: 5,
                memoryAvailableBytes: 1,
                memoryTotalBytes: 4,
                diskAvailableBytes: 1,
                diskTotalBytes: 2,
                uptimeSeconds: 10,
                battery: nil
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostResourceSnapshot(
                cpuUsagePermille: 100,
                memoryUsedBytes: 1,
                memoryAvailableBytes: 1,
                memoryTotalBytes: 0,
                diskAvailableBytes: 1,
                diskTotalBytes: 2,
                uptimeSeconds: 10,
                battery: nil
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try HostResourceSnapshot(
                cpuUsagePermille: 100,
                memoryUsedBytes: 1,
                memoryAvailableBytes: 1,
                memoryTotalBytes: 2,
                diskAvailableBytes: 3,
                diskTotalBytes: 2,
                uptimeSeconds: 10,
                battery: nil
            )
        }
    }

    @Test("Host SessionStateMachine enforces direction and negotiation for tags 28 to 32")
    func hostPowerAndResourceDirectionAndNegotiationGating() throws {
        let requestID = UUID()
        let snapshot = try Self.sampleSnapshot()
        let clientOnly: [ControlMessage] = [
            .lockMac(requestID: requestID),
            .sleepMac(requestID: requestID),
            .setResourceWatch(enabled: true)
        ]
        let hostOnly: [ControlMessage] = [
            .powerActionResult(PowerActionResult(requestID: requestID, action: .lock, status: .done)),
            .resourceSnapshot(snapshot)
        ]

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try host.handleIncomingFrame(frame)
            }
        }
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try host.handleIncomingFrame(frame)
            }
        }
        let hello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                )
            ).encode()
        )
        _ = try host.handleIncomingFrame(hello)
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(try host.handleIncomingFrame(frame) == .acceptControl(msg))
        }
    }

    @Test("Client SessionStateMachine enforces direction and negotiation for tags 28 to 32")
    func clientPowerAndResourceDirectionAndNegotiationGating() throws {
        let requestID = UUID()
        let snapshot = try Self.sampleSnapshot()
        let clientOnly: [ControlMessage] = [
            .lockMac(requestID: requestID),
            .sleepMac(requestID: requestID),
            .setResourceWatch(enabled: true)
        ]
        let hostOnly: [ControlMessage] = [
            .powerActionResult(PowerActionResult(requestID: requestID, action: .lock, status: .done)),
            .resourceSnapshot(snapshot)
        ]

        var client = SessionStateMachine(role: .client, requiresNegotiation: true)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try client.handleIncomingFrame(frame)
            }
        }
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try client.handleIncomingFrame(frame)
            }
        }
        let welcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: "Mac",
                    displays: [],
                    inputEnabled: true
                )
            ).encode()
        )
        _ = try client.handleIncomingFrame(welcome)
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(try client.handleIncomingFrame(frame) == .acceptControl(msg))
        }
    }

    private static func sampleSnapshot() throws -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: 100,
            memoryUsedBytes: 1000,
            memoryAvailableBytes: 1000,
            memoryTotalBytes: 2000,
            diskAvailableBytes: 1000,
            diskTotalBytes: 2000,
            uptimeSeconds: 60,
            battery: HostBatteryState(percent: 78, isCharging: false)
        )
    }
}
