import CoreProtocol
import Foundation
import Testing
@testable import NetworkAdapters

struct NetworkTestTimeoutError: Error, CustomStringConvertible {
    let label: String

    var description: String {
        "Timed out waiting for \(label)"
    }
}

func waitForNetworkTestCondition(
    timeout: Duration = .seconds(2),
    label: String = "network adapter test condition",
    condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw NetworkTestTimeoutError(label: label)
}

extension HostSessionArbiter {
    func waitForActiveSessionID(timeout: Duration = .seconds(2)) async -> UUID? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let sessionID = activeSessionID {
                return sessionID
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return activeSessionID
    }
}

@discardableResult
func negotiateTestSession(
    on arbiter: HostSessionArbiter,
    send: (WireFrame) async throws -> Void,
    receive: () async throws -> WireFrame
) async throws -> ControlMessage {
    let sessionID = try #require(await arbiter.waitForActiveSessionID())
    let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
    try await send(WireFrame(channel: .control, payload: hello.encode()))
    try await waitForNetworkTestCondition(label: "Host accepts hello") {
        await arbiter.negotiatedFeatures(for: sessionID) == .v1Baseline
    }
    guard case let .active(_, enabled, _) = await arbiter.sessionPhase(for: sessionID) else {
        throw NetworkAdapterError.connectionClosed
    }
    let welcome = ControlMessage.welcome(WelcomePayload(hostName: "Studio", displays: [], inputEnabled: enabled))
    try await arbiter.sendFrame(WireFrame(channel: .control, payload: welcome.encode()), forSession: sessionID)
    let reply = try await receive()
    try #require(try ControlMessage.decode(reply.payload) == welcome)
    return hello
}
