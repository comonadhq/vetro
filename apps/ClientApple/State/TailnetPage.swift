import Foundation
import NetworkAdapters
import TransportCore

struct TailnetPageStatus: Equatable, Sendable {
    let word: String
    let title: String
    let line: String
    let action: TailnetJoinAction?
    let showsProgress: Bool

    init(word: String, title: String, line: String, action: TailnetJoinAction?, showsProgress: Bool) {
        self.word = word
        self.title = title
        self.line = line
        self.action = action
        self.showsProgress = showsProgress
    }

    init(tier: TailnetClientTier, isRemoteAccessOn: Bool, node: TailnetNodeState, isStalled: Bool = false) {
        switch tier {
        case .free:
            self.init(
                word: "Upgrade",
                title: "Remote access needs Vetro Personal",
                line: "Reach your Macs from anywhere through your own tailnet. The local network pairing stays.",
                action: .upgrade,
                showsProgress: false
            )
            return
        case .personal:
            break
        }
        guard isRemoteAccessOn else {
            self.init(
                word: "Off",
                title: "Remote access is off",
                line: "Turn on remote access to reach your Macs from anywhere.",
                action: .turnOn,
                showsProgress: false
            )
            return
        }
        self.init(node: node, isStalled: isStalled)
    }

    private init(node: TailnetNodeState, isStalled: Bool) {
        switch node {
        case .stopped, .signedOut(.notSignedIn):
            self.init(
                word: "Signed out",
                title: "Sign in to your tailnet",
                line: "Sign in once on this device. Vetro then reaches your paired Macs from anywhere.",
                action: .signIn,
                showsProgress: false
            )
        case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
            self.init(
                word: "Expired",
                title: "Sign-in expired",
                line: "Renew sign-in to keep remote access. This device keeps its name and its pairings.",
                action: .renew,
                showsProgress: false
            )
        case let .awaitingLogin(url, reason: .notSignedIn):
            self.init(
                word: "Signed out",
                title: "Finish sign-in",
                line: "Finish sign-in in the browser sheet.",
                action: .continueSignIn(url),
                showsProgress: false
            )
        case .awaitingApproval:
            self.init(
                word: "Waiting for approval",
                title: "Waiting for approval",
                line: "A tailnet admin must approve this device.",
                action: .openAdminConsole,
                showsProgress: false
            )
        case .starting:
            let stalledLine = TailnetReachSummary.reason(of: .node(.controlUnreachable))
            self.init(
                word: "Connecting",
                title: "Contacting Tailscale",
                line: isStalled ? stalledLine : "This can take a few seconds.",
                action: isStalled ? .retry : nil,
                showsProgress: !isStalled
            )
        case let .running(selfNode):
            self.init(
                word: "Connected",
                title: "Signed in to your tailnet",
                line: "\(selfNode.account.loginName) on \(selfNode.account.magicDNSSuffix)",
                action: nil,
                showsProgress: false
            )
        case let .failed(failure):
            self.init(
                word: "Offline",
                title: "Remote access stopped",
                line: TailnetReachSummary.reason(of: .node(failure)),
                action: TailnetReachSummary.action(for: .node(failure)),
                showsProgress: false
            )
        }
    }
}

func tailnetDeviceNameFooter(savedName: TailnetNodeName?, returnedName: TailnetNodeName) -> String {
    guard let savedName, savedName != returnedName else {
        return "Your tailnet shows this device as \(returnedName.rawValue)."
    }
    return "The admin console keeps the name \(returnedName.rawValue). "
        + "Turn on \"Auto-generate from OS hostname\" there to use \(savedName.rawValue)."
}

enum TailnetAccountChange: Equatable, Sendable {
    case signOut
    case useAnotherAccount
}

struct TailnetAccountChangeConfirmation: Equatable, Sendable {
    let change: TailnetAccountChange
    let hostNames: [String]

    var title: String {
        switch change {
        case .signOut:
            "Sign out of your tailnet?"
        case .useAnotherAccount:
            "Use another account?"
        }
    }

    var confirmTitle: String {
        switch change {
        case .signOut:
            "Sign Out"
        case .useAnotherAccount:
            "Sign Out and Use Another Account"
        }
    }

    var message: String {
        let stays = "Each Mac stays paired and still connects on the same Wi-Fi."
        guard !hostNames.isEmpty else {
            return "No paired Mac uses remote access. " + stays
        }
        let names = hostNames.joined(separator: ", ")
        switch change {
        case .signOut:
            return "This device loses remote access to \(names). " + stays
        case .useAnotherAccount:
            return "This device loses remote access to \(names) until each Mac joins the new tailnet. " + stays
        }
    }
}

func tailnetSignOutFailureLine(_ failure: TailnetSignOutError) -> String {
    switch failure {
    case .logoutFailed:
        "Vetro signed out on this device, but the admin console still lists it. Remove it there."
    case .stateFilesRemain:
        "Vetro could not remove the saved tailnet state. Sign out again."
    case .nodeIDsRemain:
        "Vetro could not update the paired Macs. Sign out again."
    }
}

struct TailnetExpiryHint: Equatable, Sendable {
    static let window: TimeInterval = 14 * 86400

    let daysLeft: Int

    init?(keyExpiry: Date?, now: Date) {
        guard let secondsLeft = keyExpiry?.timeIntervalSince(now), secondsLeft > 0, secondsLeft <= Self.window else {
            return nil
        }
        daysLeft = max(1, Int((secondsLeft / 86400).rounded()))
    }

    var title: String {
        daysLeft == 1 ? "Sign-in expires in 1 day" : "Sign-in expires in \(daysLeft) days"
    }
}

struct TailnetPageRow: Equatable, Sendable {
    let title: String
    let value: String
}

func tailnetConnectionRows(
    from status: TailnetStatusSnapshot,
    expiryFormat: Date.FormatStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)
) -> [TailnetPageRow] {
    let addresses = status.node.addresses
    return [
        TailnetPageRow(title: "Address", value: addresses.first { !$0.contains(":") } ?? addresses.first ?? "None"),
        TailnetPageRow(
            title: "Sign-in expires",
            value: status.node.keyExpiry.map { $0.formatted(expiryFormat) } ?? "Never"
        ),
        TailnetPageRow(title: "Relay", value: status.homeRelayRegion ?? "Not chosen yet")
    ]
}

struct TailnetPageHostRow: Equatable, Identifiable, Sendable {
    let id: String
    let nodeName: String
    let pathWord: String
}

func tailnetPageHostRows(hosts: [PairedHostRecord], status: TailnetStatusSnapshot) -> [TailnetPageHostRow] {
    hosts.compactMap { host in
        guard let route = host.tailnetRoute else {
            return nil
        }
        let peer = status.peer(stableNodeID: host.stableNodeID, route: route)
        let peerName = peer.flatMap { try? TailnetRoute(magicDNSName: $0.dnsName) }?.node
        return TailnetPageHostRow(
            id: host.publicKeyHex,
            nodeName: (peerName ?? route.node).rawValue,
            pathWord: (peer?.path ?? .offline).word
        )
    }
}

extension TailnetStatusSnapshot {
    func peer(stableNodeID: String?, route: TailnetRoute) -> TailnetPeerSnapshot? {
        peers.first { $0.stableNodeID.rawValue == stableNodeID }
            ?? peers.first { (try? TailnetRoute(magicDNSName: $0.dnsName)) == route }
    }
}

extension TailnetPeerPath {
    var word: String {
        switch self {
        case .direct:
            "Direct"
        case .peerRelay:
            "Peer relay"
        case .relay:
            "Relay"
        case .idle:
            "Idle"
        case .offline:
            "Offline"
        }
    }
}
