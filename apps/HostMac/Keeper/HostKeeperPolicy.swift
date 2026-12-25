import Foundation

enum HostKeeperAction: Equatable, Sendable {
    case open(after: Duration)
    case lookAgain(after: Duration)
}

struct HostKeeperPolicy {
    static let faultDelays: [Duration] = [.zero, .seconds(5), .seconds(15), .seconds(30), .seconds(60)]
    static let quietTime: Duration = .seconds(600)
    static let quitPollInterval: Duration = .seconds(10)

    private var opensAfterSignIn: Bool
    private var faultsInARow = 0
    private var lastFault: ContinuousClock.Instant?

    init(isHostRunning: Bool) {
        opensAfterSignIn = !isHostRunning
    }

    mutating func action(after end: HostRunEnd, now: ContinuousClock.Instant) -> HostKeeperAction {
        guard !opensAfterSignIn else {
            opensAfterSignIn = false
            return .open(after: .zero)
        }
        switch end {
        case .quit:
            return .lookAgain(after: Self.quitPollInterval)
        case .fault:
            if let lastFault, now - lastFault > Self.quietTime {
                faultsInARow = 0
            }
            lastFault = now
            defer { faultsInARow += 1 }
            return .open(after: Self.faultDelays[min(faultsInARow, Self.faultDelays.count - 1)])
        }
    }
}
