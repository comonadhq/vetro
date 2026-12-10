import Foundation
import NetworkAdapters
import TransportCore

enum TailnetPageStatusTone: Equatable, Sendable {
    case connected
    case attention
    case neutral
}

struct TailnetPageStatus: Equatable, Sendable {
    let tone: TailnetPageStatusTone
    let word: LocalizedStringResource
    let title: LocalizedStringResource
    let line: LocalizedStringResource
    let action: TailnetJoinAction?
    let showsProgress: Bool

    init(
        tone: TailnetPageStatusTone = .neutral,
        word: LocalizedStringResource,
        title: LocalizedStringResource,
        line: LocalizedStringResource,
        action: TailnetJoinAction?,
        showsProgress: Bool
    ) {
        self.tone = tone
        self.word = word
        self.title = title
        self.line = line
        self.action = action
        self.showsProgress = showsProgress
    }

    init(
        isRemoteAccessOn: Bool,
        node: TailnetNodeState,
        isStalled: Bool = false,
        onlyReachableMacName: String? = nil
    ) {
        guard isRemoteAccessOn else {
            let line: LocalizedStringResource = if let macName = onlyReachableMacName {
                "Turn on remote access to reach \(macName) from anywhere."
            } else {
                "Turn on remote access to reach your Macs from anywhere."
            }
            self.init(
                tone: .neutral,
                word: "Off",
                title: "Remote access is off",
                line: line,
                action: .turnOn,
                showsProgress: false
            )
            return
        }
        self.init(node: node, isStalled: isStalled, onlyReachableMacName: onlyReachableMacName)
    }

    private init(node: TailnetNodeState, isStalled: Bool, onlyReachableMacName: String?) {
        switch node {
        case .stopped, .signedOut(.notSignedIn):
            self.init(signedOutOnlyReachableMacName: onlyReachableMacName)
        case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
            let renew = TailnetReachSummary.renew
            self.init(
                tone: .attention,
                word: renew.word,
                title: "Sign-in expired",
                line: renew.line,
                action: renew.action,
                showsProgress: false
            )
        case let .awaitingLogin(url, reason: .notSignedIn):
            self.init(
                tone: .neutral,
                word: "Signed out",
                title: "Finish sign-in",
                line: "Finish sign-in in the browser sheet.",
                action: .continueSignIn(url),
                showsProgress: false
            )
        case .awaitingApproval, .starting, .running, .failed:
            self.init(activeOrFailedNode: node, isStalled: isStalled)
        }
    }

    private init(activeOrFailedNode node: TailnetNodeState, isStalled: Bool) {
        switch node {
        case .awaitingApproval:
            self.init(
                tone: .attention,
                word: "Waiting for approval",
                title: "Waiting for approval",
                line: "A tailnet admin must approve this device.",
                action: .openAdminConsole,
                showsProgress: false
            )
        case .starting:
            let stalledLine = TailnetReachSummary.reason(of: .node(.controlUnreachable))
            self.init(
                tone: .neutral,
                word: "Connecting",
                title: "Contacting Tailscale",
                line: isStalled ? stalledLine : "This can take a few seconds.",
                action: isStalled ? .retry : nil,
                showsProgress: !isStalled
            )
        case let .running(selfNode):
            self.init(
                tone: .connected,
                word: "Connected",
                title: "Signed in to your tailnet",
                line: "\(selfNode.account.loginName) on \(selfNode.account.magicDNSSuffix)",
                action: nil,
                showsProgress: false
            )
        case let .failed(failure):
            self.init(
                tone: .attention,
                word: "Offline",
                title: "Remote access stopped",
                line: TailnetReachSummary.reason(of: .node(failure)),
                action: TailnetReachSummary.action(for: .node(failure)),
                showsProgress: false
            )
        case .stopped, .signedOut, .awaitingLogin:
            self.init(signedOutOnlyReachableMacName: nil)
        }
    }

    private init(signedOutOnlyReachableMacName macName: String?) {
        let line: LocalizedStringResource = if let macName {
            "Sign in once on this device. Vetro then reaches \(macName) from anywhere."
        } else {
            "Sign in once on this device. Vetro then reaches your paired Macs from anywhere."
        }
        self.init(
            tone: .neutral,
            word: "Signed out",
            title: "Sign in to your tailnet",
            line: line,
            action: .signIn,
            showsProgress: false
        )
    }
}

func tailnetDeviceNameFooter(
    savedName: TailnetNodeName?,
    returnedName: TailnetNodeName
) -> LocalizedStringResource {
    guard let savedName, savedName != returnedName else {
        return "Your tailnet shows this device as \(returnedName.rawValue)."
    }
    return """
    The admin console keeps the name \(returnedName.rawValue). \
    Turn on "Auto-generate from OS hostname" there to use \(savedName.rawValue).
    """
}

enum TailnetAccountChange: Equatable, Sendable {
    case signOut
    case useAnotherAccount
}

struct TailnetAccountChangeConfirmation: Equatable, Sendable {
    let change: TailnetAccountChange
    let hostNames: [String]

    var title: LocalizedStringResource {
        switch change {
        case .signOut:
            "Sign out of your tailnet?"
        case .useAnotherAccount:
            "Use another account?"
        }
    }

    var confirmTitle: LocalizedStringResource {
        switch change {
        case .signOut:
            "Sign Out"
        case .useAnotherAccount:
            "Sign Out and Use Another Account"
        }
    }

    var message: LocalizedStringResource {
        guard !hostNames.isEmpty else {
            return "No paired Mac uses remote access. Each Mac stays paired and still connects on the same Wi-Fi."
        }
        let names = hostNames.formatted(.list(type: .and))
        switch change {
        case .signOut:
            return """
            This device loses remote access to \(names). \
            Each Mac stays paired and still connects on the same Wi-Fi.
            """
        case .useAnotherAccount:
            return """
            This device loses remote access to \(names) until each Mac joins the new tailnet. \
            Each Mac stays paired and still connects on the same Wi-Fi.
            """
        }
    }
}

func tailnetSignOutFailureLine(_ failure: TailnetSignOutError) -> LocalizedStringResource {
    switch failure {
    case .logoutFailed:
        "Vetro signed out on this device, but the admin console still lists it. Remove it there."
    case .stateFilesRemain:
        "Vetro could not remove the saved tailnet state. Sign out again."
    case .nodeIDsRemain:
        "Vetro could not update the paired Macs. Sign out again."
    }
}

extension TailnetExpiryHint {
    var title: LocalizedStringResource {
        "Sign-in expires in \(daysLeft) days"
    }
}

enum TailnetPageRowValue: Equatable, Sendable {
    case localized(LocalizedStringResource)
    case verbatim(String)
}

struct TailnetPageRow: Equatable, Identifiable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let value: TailnetPageRowValue
}

func tailnetConnectionRows(
    from status: TailnetStatusSnapshot,
    expiryFormat: Date.FormatStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)
) -> [TailnetPageRow] {
    let addresses = status.node.addresses
    let addressValue: TailnetPageRowValue = if let addr = addresses.first(where: { !$0.contains(":") })
        ?? addresses.first {
        .verbatim(addr)
    } else {
        .localized("None")
    }
    let expiryValue: TailnetPageRowValue = if let expiry = status.node.keyExpiry {
        .verbatim(expiry.formatted(expiryFormat))
    } else {
        .localized("Never")
    }
    let relayValue: TailnetPageRowValue = if let relay = status.homeRelayRegion {
        .verbatim(relay)
    } else {
        .localized("Not chosen yet")
    }
    return [
        TailnetPageRow(id: "address", title: "Address", value: addressValue),
        TailnetPageRow(id: "expiry", title: "Sign-in expires", value: expiryValue),
        TailnetPageRow(id: "relay", title: "Relay", value: relayValue)
    ]
}

struct TailnetPageHostRow: Equatable, Identifiable, Sendable {
    let id: String
    let nodeName: String
    let pathWord: LocalizedStringResource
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
    var word: LocalizedStringResource {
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
