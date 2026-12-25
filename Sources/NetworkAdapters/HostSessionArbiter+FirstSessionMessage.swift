import Foundation

public struct FirstSessionMessageLimit: Sendable {
    public static let defaultDuration = Duration.seconds(15)

    let duration: Duration
    let clock: any Clock<Duration>

    public init(duration: Duration = defaultDuration, clock: any Clock<Duration> = ContinuousClock()) {
        self.duration = duration
        self.clock = clock
    }
}

extension HostSessionArbiter {
    func limitWaitForFirstMessage(of sessionID: UUID) -> Task<Void, Never> {
        let limit = firstSessionMessageLimit
        return Task { [weak self] in
            guard await (try? limit.clock.sleep(for: limit.duration)) != nil else {
                return
            }
            await self?.endSilentSession(sessionID)
        }
    }

    private func endSilentSession(_ sessionID: UUID) async {
        await awaitDisplacementResolution(for: sessionID)
        guard let active = activeConnection, active.id == sessionID, !active.stateMachine.hasExchangedHello else {
            return
        }
        await terminateSession(sessionID, cause: .requestTimedOut)
    }
}
