import CoreProtocol
import Foundation
import Testing

@Suite("The addresses of a Host on the wire")
struct HostAddressProtocolTests {
    @Test("The list keeps its bytes and refuses a wrong one [control:new-address-bytes]")
    func listKeepsItsBytes() throws {
        let node = try HostTailscaleNode(stableNodeID: "nA", signerLoginName: "a@b")
        let full = try ControlMessage.hostAddresses(HostAddressList(
            addresses: ["lan://1", "cf://h"],
            pausedKinds: .tailscale,
            tailscaleNode: node
        ))
        let fullBytes: [UInt8] = [96, 2, 1, 0, 2] + Array("nA".utf8) + [0, 3] + Array("a@b".utf8)
            + [2, 0, 7] + Array("lan://1".utf8) + [0, 6] + Array("cf://h".utf8)
        let empty = try ControlMessage.hostAddresses(HostAddressList(
            addresses: [],
            pausedKinds: .all,
            tailscaleNode: nil
        ))
        #expect(try full.encode() == Data(fullBytes))
        #expect(try empty.encode() == Data([96, 7, 0, 0]))
        #expect(try ControlMessage.decode(full.encode()) == full)
        #expect(try ControlMessage.decode(empty.encode()) == empty)
        let wrong: [[UInt8]] = [
            [96], [96, 8, 0, 0], [96, 0, 2, 0], [96, 0, 0, 9], [96, 0, 0, 1], [96, 0, 0, 1, 0, 0], [96, 0, 0, 0, 1],
            [96, 0, 0, 2, 0, 1, 97, 0, 1, 97], [96, 0, 1, 0, 0, 0, 1, 97, 0], [96, 0, 0, 1, 1, 1] + [UInt8](
                repeating: 97,
                count: 257
            )
        ]
        for bytes in wrong {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(bytes)) }
        }
    }

    @Test("The list needs bit 24, a welcome and its direction [control:new-address-direction]")
    func listNeedsTheFeatureAndTheDirection() throws {
        #expect(ProtocolFeatureSet.newAddresses.rawValue == UInt64(1) << 24)
        let list = try ControlMessage.hostAddresses(HostAddressList(
            addresses: ["lan://1"],
            pausedKinds: [],
            tailscaleNode: nil
        ))
        let frame = try WireFrame(channel: .control, payload: list.encode())
        var early = try machine(.client)
        #expect(throws: ProtocolError.self) { _ = try early.handleIncomingFrame(frame) }
        var current = try agreed(.client, with: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptControl(list))
        var host = try agreed(.host, with: .v1Baseline)
        #expect(throws: ProtocolError.self) { _ = try host.handleIncomingFrame(frame) }
        var withOlderHost = try agreed(.client, with: .v1Baseline.subtracting(.newAddresses))
        #expect(throws: ProtocolError.invalidState(expected: "newAddresses", actual: "featureNotNegotiated")) {
            _ = try withOlderHost.handleIncomingFrame(frame)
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
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: first.encode()))
        return machine
    }
}
