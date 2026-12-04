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
        title = "Reach \(hostName) from anywhere"
        switch reach {
        case .lanOnly, .connected:
            return nil
        case .upgrade:
            line = "Vetro Personal adds remote access. The local network pairing stays."
            tone = .offer
            action = .upgrade
        case .turnOn:
            line = "Remote access is off on this device."
            tone = .offer
            action = .turnOn
        case .signIn:
            line = "Sign in once on this device to join the tailnet of \(hostName)."
            tone = .offer
            action = .signIn
        case let .finishSignIn(url):
            line = "Finish sign-in in the browser sheet."
            tone = .progress
            action = .continueSignIn(url)
        case .awaitingApproval:
            line = "Waiting for approval. A tailnet admin must approve this device."
            tone = .progress
            action = nil
        case .contactingTailscale:
            line = isStalled ? "Tailscale did not answer. Check the network." : "Contacting Tailscale"
            tone = isStalled ? .blocked : .progress
            action = isStalled ? .retry : nil
        case .findingRoute:
            line = isStalled ? "\(hostName) did not answer on the tailnet. Make sure Vetro runs on it."
                : "Finding a route"
            tone = isStalled ? .blocked : .progress
            action = isStalled ? .retry : nil
        case let .wrongAccount(mismatch):
            line = "This device uses \(mismatch.nodeLoginName) on \(mismatch.nodeTailnet). "
                + "\(hostName) uses \(mismatch.hostSignerLoginName ?? mismatch.hostTailnet)."
            tone = .blocked
            action = .useAnotherAccount
        case .offline:
            line = "\(hostName) is offline on the tailnet."
            tone = .blocked
            action = .retry
        case let .failed(failure):
            line = Self.reason(of: failure)
            tone = .blocked
            action = .retry
        case .ready:
            line = "Ready on Wi-Fi and cellular"
            tone = .success
            action = nil
        }
    }

    private static func reason(of failure: TailnetReachFailure) -> String {
        switch failure {
        case .node(.controlUnreachable):
            "Tailscale did not answer. Check the network."
        case .node(.stateUnreadable):
            "The tailnet state on this device does not open. Sign in again."
        case let .node(.library(code)):
            "The tailnet node stopped with code \(code)."
        case let .route(reason):
            reason
        }
    }
}
