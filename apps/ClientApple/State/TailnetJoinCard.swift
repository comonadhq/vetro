import Foundation
import TransportCore

enum TailnetJoinAction: Equatable, Sendable {
    case upgrade(RouteDenial)
    case turnOn
    case signIn
    case continueSignIn(URL)
    case useAnotherAccount
    case openAdminConsole
    case signInAgain
    case renew
    case retry
    case signOut

    static let adminConsoleURL = URL(string: "https://login.tailscale.com/admin/machines")

    var title: LocalizedStringResource {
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
        case .openAdminConsole:
            "Open Admin Console"
        case .signInAgain:
            "Sign In Again"
        case .renew:
            "Renew Sign-In"
        case .retry:
            "Retry"
        case .signOut:
            "Sign Out…"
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
    let title: LocalizedStringResource
    let line: LocalizedStringResource
    let tone: TailnetJoinTone
    let action: TailnetJoinAction?

    init?(reach: TailnetReach, hostName: String, isStalled: Bool) {
        guard let tone = Self.tone(of: reach) else {
            return nil
        }
        let summary = TailnetReachSummary(reach: reach, hostName: hostName, isStalled: isStalled)
        title = "Reach \(hostName) from anywhere"
        line = summary.line
        self.tone = summary.action == .retry ? .blocked : tone
        action = summary.action
    }

    private static func tone(of reach: TailnetReach) -> TailnetJoinTone? {
        switch reach {
        case .lanOnly, .connected:
            nil
        case .upgrade, .turnOn, .signIn, .renew:
            .offer
        case .finishSignIn, .awaitingApproval, .contactingTailscale, .findingRoute:
            .progress
        case .wrongAccount, .offline, .failed:
            .blocked
        case .ready:
            .success
        }
    }
}
