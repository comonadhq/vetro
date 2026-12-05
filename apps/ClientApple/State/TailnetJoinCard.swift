import Foundation
import TransportCore

enum TailnetJoinAction: Equatable, Sendable {
    case upgrade
    case turnOn
    case signIn
    case continueSignIn(URL)
    case useAnotherAccount
    case retry

    var title: String {
        switch self {
        case .upgrade:
            "Upgrade to Vetro Personal"
        case .turnOn:
            "Turn On"
        case .signIn:
            "Sign in to your tailnet"
        case .continueSignIn:
            "Continue Sign-In"
        case .useAnotherAccount:
            "Use another account"
        case .retry:
            "Retry"
        }
    }
}

enum TailnetJoinTone: Equatable, Sendable {
    case offer
    case progress
    case blocked
    case success
}

struct TailnetJoinCard: Equatable, Sendable {
    static let stallSeconds = 15

    let title: String
    let line: String
    let tone: TailnetJoinTone
    let action: TailnetJoinAction?

    init?(reach: TailnetReach, hostName: String, isStalled: Bool) {
        guard let tone = Self.tone(of: reach) else {
            return nil
        }
        title = "Reach \(hostName) from anywhere"
        if isStalled, let stalledLine = Self.stalledLine(of: reach, hostName: hostName) {
            line = stalledLine
            self.tone = .blocked
            action = .retry
        } else {
            let summary = TailnetReachSummary(reach: reach, hostName: hostName)
            line = summary.line
            self.tone = tone
            action = summary.action
        }
    }

    private static func tone(of reach: TailnetReach) -> TailnetJoinTone? {
        switch reach {
        case .lanOnly, .connected:
            nil
        case .upgrade, .turnOn, .signIn:
            .offer
        case .finishSignIn, .awaitingApproval, .contactingTailscale, .findingRoute:
            .progress
        case .wrongAccount, .offline, .failed:
            .blocked
        case .ready:
            .success
        }
    }

    private static func stalledLine(of reach: TailnetReach, hostName: String) -> String? {
        switch reach {
        case .contactingTailscale:
            TailnetReachSummary.reason(of: .node(.controlUnreachable))
        case .findingRoute:
            "\(hostName) did not answer on the tailnet. Make sure Vetro runs on it."
        case .lanOnly, .upgrade, .turnOn, .signIn, .finishSignIn, .awaitingApproval, .wrongAccount, .offline,
             .ready, .connected, .failed:
            nil
        }
    }
}
