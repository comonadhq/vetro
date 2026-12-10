import Foundation
import TransportCore

struct TailnetReachSummary: Equatable, Sendable {
    static let stallSeconds = 15
    static let renew = TailnetReachSummary(
        word: "Expired",
        line: "Renew sign-in to keep remote access. This device keeps its name and its pairings.",
        action: .renew
    )

    let word: LocalizedStringResource
    let line: LocalizedStringResource
    let action: TailnetJoinAction?

    init(word: LocalizedStringResource, line: LocalizedStringResource, action: TailnetJoinAction?) {
        self.word = word
        self.line = line
        self.action = action
    }

    init(reach: TailnetReach, hostName: String, isStalled: Bool = false) {
        switch reach {
        case .lanOnly:
            self.init(
                word: "LAN only",
                line: """
                \(hostName) has no tailnet route. To add one, open Pair Device in Vetro for Mac Settings \
                on the Mac and scan its code.
                """,
                action: nil
            )
        case let .upgrade(denial):
            let line = UpgradePromptReason(denial, includedHostName: nil).headline
            self.init(word: "Upgrade", line: line, action: .upgrade(denial))
        case .turnOn:
            self.init(word: "Turn On", line: "Remote access is off on this device.", action: .turnOn)
        case .signIn:
            self.init(
                word: "Sign in",
                line: "Sign in once on this device to join the tailnet of \(hostName).",
                action: .signIn
            )
        case .renew:
            self = Self.renew
        case let .finishSignIn(url):
            self.init(word: "Sign in", line: "Finish sign-in in the browser sheet.", action: .continueSignIn(url))
        case .awaitingApproval:
            self.init(
                word: "Waiting for approval",
                line: "Waiting for approval. A tailnet admin must approve this device.",
                action: .openAdminConsole
            )
        case let .wrongAccount(mismatch):
            self.init(wrongAccount: mismatch, hostName: hostName)
        case .contactingTailscale, .findingRoute:
            self.init(progressOf: reach, hostName: hostName, isStalled: isStalled)
        case .offline:
            self.init(word: "Offline", line: "\(hostName) is offline on the tailnet.", action: .retry)
        case let .failed(failure):
            self.init(word: Self.word(of: failure), line: Self.reason(of: failure), action: Self.action(for: failure))
        case .ready, .connected:
            self.init(reachedBy: reach)
        }
    }

    private init(wrongAccount mismatch: TailnetAccountMismatch, hostName: String) {
        let line: LocalizedStringResource = if let hostSigner = mismatch.hostSignerLoginName {
            """
            This device uses \(mismatch.nodeLoginName) on \(mismatch.nodeTailnet). \
            \(hostName) uses \(hostSigner) on \(mismatch.hostTailnet).
            """
        } else {
            """
            This device uses \(mismatch.nodeLoginName) on \(mismatch.nodeTailnet). \
            \(hostName) is on \(mismatch.hostTailnet).
            """
        }
        self.init(word: "Sign in", line: line, action: .useAnotherAccount)
    }

    private init(reachedBy reach: TailnetReach) {
        let isConnected = reach == .connected
        self.init(
            word: isConnected ? "Connected" : "Ready",
            line: isConnected ? "Connected over the tailnet" : "Ready on Wi-Fi and cellular",
            action: nil
        )
    }

    private init(progressOf reach: TailnetReach, hostName: String, isStalled: Bool) {
        let isContacting = reach == .contactingTailscale
        let progressLine: LocalizedStringResource = isContacting ? "Contacting Tailscale" : "Finding a route"
        let stalledLine: LocalizedStringResource = isContacting
            ? Self.reason(of: .node(.controlUnreachable))
            : "\(hostName) did not answer on the tailnet. Make sure Vetro runs on it."
        self.init(
            word: "Finding a route",
            line: isStalled ? stalledLine : progressLine,
            action: isStalled ? .retry : nil
        )
    }

    private static func word(of failure: TailnetReachFailure) -> LocalizedStringResource {
        switch failure {
        case .node:
            "Offline"
        case .route:
            "Route failed"
        }
    }

    static func reason(of failure: TailnetReachFailure) -> LocalizedStringResource {
        switch failure {
        case .node(.controlUnreachable):
            "Tailscale did not answer. Check the network."
        case .node(.stateUnreadable):
            "The tailnet state on this device does not open. Sign in again."
        case .node(.library):
            "The tailnet node stopped. Try again."
        case let .route(reason):
            LocalizedStringResource(String.LocalizationValue(stringLiteral: reason))
        }
    }

    static func action(for failure: TailnetReachFailure) -> TailnetJoinAction {
        switch failure {
        case .node(.stateUnreadable):
            .signInAgain
        case .node(.controlUnreachable), .node(.library), .route:
            .retry
        }
    }
}
