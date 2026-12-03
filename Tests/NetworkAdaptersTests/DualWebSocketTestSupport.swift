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
