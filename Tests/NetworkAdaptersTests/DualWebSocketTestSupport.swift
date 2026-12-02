import Foundation
@testable import NetworkAdapters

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
