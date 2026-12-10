import Foundation
import TransportCore

enum TailnetSignInLine: Equatable, Sendable {
    case progress(LocalizedStringResource)
    case continueSignIn
    case signIn
    case blocked(reason: LocalizedStringResource)
    case signInAgain(reason: LocalizedStringResource)

    init?(state: TailnetNodeState, isStalled: Bool, isBrowserClosed: Bool) {
        switch state {
        case .running, .awaitingApproval:
            return nil
        case .awaitingLogin:
            self = isBrowserClosed ? .continueSignIn : .progress("Finish sign-in in the browser sheet")
        case .failed(.stateUnreadable):
            self = .signInAgain(reason: TailnetReachSummary.reason(of: .node(.stateUnreadable)))
        case let .failed(failure):
            self = .blocked(reason: TailnetReachSummary.reason(of: .node(failure)))
        case .stopped:
            self = .signIn
        case .starting, .signedOut:
            self = isStalled
                ? .blocked(reason: TailnetReachSummary.reason(of: .node(.controlUnreachable)))
                : .progress("Contacting Tailscale")
        }
    }
}
