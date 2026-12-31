import Foundation
import TransportCore

enum TailnetJoinAction: Equatable, Sendable {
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

    init?(reach: TailnetReach, hostName: String, isStalled: Bool, isPairing: Bool = false) {
        guard let tone = Self.tone(of: reach) else {
            return nil
        }
        let summary = TailnetReachSummary(reach: reach, hostName: hostName, isStalled: isStalled)
        let isOfferForCode = isPairing && tone == .offer
        title = isOfferForCode ? "You are not on the Wi-Fi of \(hostName)" : "Reach \(hostName) from anywhere"
        line = isOfferForCode ? "Join that Wi-Fi, or sign in to Tailscale to pair from here." : summary.line
        self.tone = summary.action == .retry ? .blocked : tone
        action = summary.action
    }

    private static func tone(of reach: TailnetReach) -> TailnetJoinTone? {
        switch reach {
        case .lanOnly, .connected:
            nil
        case .turnOn, .signIn, .renew:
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
