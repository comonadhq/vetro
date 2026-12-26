import CoreProtocol
import Foundation
import Testing

@Suite("Host Status Protocol")
struct HostStatusProtocolTests {
    private static let requestID = UUID(uuid: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15))

    private static func messages() throws -> [HostStatusMessage] {
        let reading = try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 18,
            memoryAvailableBytes: 6,
            memoryTotalBytes: 24,
            diskAvailableBytes: 212,
            diskTotalBytes: 1000,
            uptimeSeconds: 7,
            battery: HostBatteryState(percent: 80, isCharging: true)
        )
        return [.ask(requestID: requestID), .reading(requestID: requestID, reading), .notReady(requestID: requestID)]
    }

    @Test("Each status message keeps its bytes and refuses a cut, a tail and an unknown kind [control:status-wire]")
    func wire() throws {
        let ask = try ControlMessage.hostStatus(.ask(requestID: Self.requestID)).encode()
        #expect(ask == Data([62, 1] + Array(0 ... 15)))
        for message in try Self.messages().map(ControlMessage.hostStatus) {
            let bytes = try message.encode()
            #expect(try ControlMessage.decode(bytes) == message)
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes + [0]) }
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown host status kind 4")) {
            try ControlMessage.decode(Data([62, 4] + Array(0 ... 15)))
        }
    }

    @Test("A Session takes no status message in any direction [control:status-no-session]")
    func noSession() throws {
        for role in [SessionRole.host, .client] {
            var session = SessionStateMachine(role: role, requiresNegotiation: false)
            try session.completeHandshake(peerID: "peer", inputEnabled: true)
            for message in try Self.messages() {
                let frame = try WireFrame(channel: .control, payload: ControlMessage.hostStatus(message).encode())
                #expect(throws: ProtocolError.self) { try session.handleIncomingFrame(frame) }
            }
        }
    }
}
