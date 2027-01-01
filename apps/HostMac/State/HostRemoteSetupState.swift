import Foundation
import NetworkAdapters
import TransportCore

enum RemoteSetupAction: Equatable, Sendable {
    case startHosting
    case signIn
    case renew
    case signInAgain
    case cancel
    case openAdminConsole
    case retry
    case signOut

    var title: String {
        switch self {
        case .startHosting:
            "Start Sharing"
        case .signIn:
            "Sign In to Tailscale"
        case .renew:
            "Renew Sign-In"
        case .signInAgain:
            "Sign In Again"
        case .cancel:
            "Cancel"
        case .openAdminConsole:
            "Open Admin Console"
        case .retry:
            "Retry"
        case .signOut:
            "Sign Out…"
        }
    }
}

struct RemoteSetupStep: Equatable, Sendable {
    let line: String
    let action: RemoteSetupAction?
    let showsProgress: Bool
}

func remoteSetupStep(
    for state: TailnetNodeState,
    openedSignInURL: URL?,
    hasStoredSignIn: Bool,
    isHosting: Bool
) -> RemoteSetupStep {
    switch state {
    case .stopped where hasStoredSignIn && !isHosting:
        RemoteSetupStep(line: "Starts when a phone can connect", action: .startHosting, showsProgress: false)
    case let .awaitingLogin(signInURL, _) where signInURL == openedSignInURL:
        RemoteSetupStep(line: "Finish sign-in in your browser", action: .cancel, showsProgress: true)
    case .stopped, .signedOut(.notSignedIn), .awaitingLogin(_, reason: .notSignedIn):
        RemoteSetupStep(line: "Not signed in", action: .signIn, showsProgress: false)
    case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
        RemoteSetupStep(line: "Sign-in expired", action: .renew, showsProgress: false)
    case .starting:
        RemoteSetupStep(line: "Contacting Tailscale", action: .cancel, showsProgress: true)
    case .awaitingApproval:
        RemoteSetupStep(line: "Waiting for approval", action: .openAdminConsole, showsProgress: false)
    case let .running(node):
        RemoteSetupStep(line: "Signed in as \(node.account.loginName)", action: .signOut, showsProgress: false)
    case .failed(.controlUnreachable):
        RemoteSetupStep(
            line: "Vetro can’t reach Tailscale. Check the internet connection.",
            action: .retry,
            showsProgress: false
        )
    case .failed(.stateUnreadable):
        RemoteSetupStep(
            line: "Vetro can’t read its Tailscale sign-in. Sign in again.",
            action: .signInAgain,
            showsProgress: false
        )
    case .failed(.library):
        RemoteSetupStep(line: "Tailscale stopped on this Mac. Try again.", action: .retry, showsProgress: false)
    }
}

func remoteSetupNextStep(
    for state: TailnetNodeState,
    hasStoredSignIn: Bool,
    isHosting: Bool
) -> String? {
    switch state {
    case .running:
        nil
    case .starting:
        "Vetro contacts Tailscale. Wait a moment."
    case .stopped where hasStoredSignIn && !isHosting:
        "Wait until a phone can connect."
    case .awaitingApproval:
        "Approve this Mac in the admin console first."
    case .failed(.controlUnreachable), .failed(.library):
        "Tailscale doesn’t work now. Click Retry first."
    case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
        "Renew the Tailscale sign-in first."
    case .stopped, .signedOut(.notSignedIn), .awaitingLogin(_, reason: .notSignedIn), .failed(.stateUnreadable):
        "Sign in to your Tailscale account first."
    }
}

func tailnetNodeNameLine(savedName: TailnetNodeName?, returnedName: TailnetNodeName) -> String? {
    guard let savedName, savedName != returnedName else {
        return nil
    }
    return "The admin console keeps the name \(returnedName.rawValue). "
        + "Turn on \"Auto-generate from OS hostname\" there to use \(savedName.rawValue)."
}

struct RemoteSetupRow: Equatable, Sendable {
    let title: String
    let value: String
}

func remoteSetupConnectionRows(
    from status: TailnetNodeStatus,
    expiryFormat: Date.FormatStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)
) -> [RemoteSetupRow] {
    guard let node = status.selfNode else {
        return []
    }
    let address = node.addresses.first { !$0.contains(":") } ?? node.addresses.first ?? "None"
    return [
        RemoteSetupRow(title: "Account", value: node.account.loginName),
        RemoteSetupRow(title: "Tailscale Address", value: address),
        RemoteSetupRow(title: "Sign-in expires", value: node.keyExpiry.map { $0.formatted(expiryFormat) } ?? "Never"),
        RemoteSetupRow(title: "Home relay", value: status.homeRelayRegion ?? "Not chosen yet")
    ]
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

    var sentence: String {
        switch self {
        case .direct:
            "Straight to this Mac, the fastest path"
        case .peerRelay:
            "Through another of your devices"
        case .relay:
            "Through a Tailscale server"
        case .idle:
            "Nothing moves now"
        case .offline:
            "Tailscale doesn’t see this device"
        }
    }
}

struct RemoteSetupPairedClientRow: Equatable, Identifiable, Sendable {
    let id: String
    let deviceName: String
    let nodeName: String?
    let path: TailnetPeerPath?
    let pairedAt: Date

    var pathWord: String? {
        path?.word
    }

    var symbol: String {
        deviceName.localizedCaseInsensitiveContains("iPad") ? "ipad" : "iphone"
    }

    var detail: String? {
        let parts = [nodeName, path?.sentence].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func line(
        isConnected: Bool,
        dateFormat: Date.FormatStyle = .dateTime.day().month(.wide).year()
    ) -> String {
        if isConnected {
            return "Connected now"
        }
        switch path {
        case .direct, .peerRelay, .relay, .idle:
            return "Ready with Tailscale"
        case .offline, nil:
            return "Paired \(pairedAt.formatted(dateFormat))"
        }
    }
}

func remoteSetupPairedClientRows(
    peers: [PairedPeer],
    status: TailnetNodeStatus?
) -> [RemoteSetupPairedClientRow] {
    peers.map { peer in
        func row(nodeName: String?, path: TailnetPeerPath?) -> RemoteSetupPairedClientRow {
            RemoteSetupPairedClientRow(
                id: peer.publicKeyHex,
                deviceName: peer.name,
                nodeName: nodeName,
                path: path,
                pairedAt: Date(timeIntervalSince1970: TimeInterval(peer.pairedAtUnixSeconds))
            )
        }
        guard let nodeID = peer.tailnetNodeID, let status else {
            return row(nodeName: nil, path: nil)
        }
        guard let peerStatus = status.peers.first(where: { $0.stableNodeID == nodeID }) else {
            return row(nodeName: nil, path: .offline)
        }
        return row(nodeName: tailnetPeerNodeName(peerStatus), path: classifyPeerPath(peerStatus.pathInput))
    }
}

func tailnetPeerNodeName(_ peer: TailnetPeerStatus) -> String {
    let label = peer.dnsName.split(separator: ".").first.map(String.init) ?? ""
    return label.isEmpty ? peer.hostName : label
}

struct TailnetJoin: Equatable, Sendable {
    let deviceName: String
    let nodeName: String

    var line: String {
        "\(deviceName) joined as \(nodeName)"
    }
}

func newTailnetJoin(previous: [PairedPeer], current: [PairedPeer], peerPublicKeyHex: String) -> PairedPeer? {
    guard let joined = current.first(where: { $0.publicKeyHex == peerPublicKeyHex }),
          let nodeID = joined.tailnetNodeID
    else {
        return nil
    }
    let previousNodeID = previous.first { $0.publicKeyHex == peerPublicKeyHex }?.tailnetNodeID
    return previousNodeID == nodeID ? nil : joined
}

extension TailnetNodeState {
    var runningNode: TailnetSelf? {
        guard case let .running(node) = self else {
            return nil
        }
        return node
    }
}

extension TailnetNodeStatus {
    var runningNode: TailnetSelf? {
        backendState == .running ? selfNode : nil
    }
}

enum TailnetSignInPage: Equatable, Sendable {
    case notAsked
    case asked
    case opened(URL)

    func opensByItself(_ signInURL: URL, reason: TailnetSignedOutReason) -> Bool {
        switch self {
        case .asked:
            true
        case .notAsked:
            reason == .notSignedIn
        case let .opened(openedURL):
            openedURL != signInURL && reason == .notSignedIn
        }
    }
}

struct TailnetSignOutConfirmation: Equatable, Sendable {
    let remoteClientCount: Int?

    init(pairedPeers: [PairedPeer]?) {
        remoteClientCount = pairedPeers?.count { $0.tailnetNodeID != nil }
    }

    var message: String {
        let stay = "stay paired and still connect on the same Wi-Fi."
        switch remoteClientCount {
        case nil:
            return "Vetro can’t read its devices. Each device can lose remote access to this Mac."
        case 0:
            return "No paired device uses remote access. Each device stays paired."
        case 1:
            return "1 paired device will lose remote access to this Mac. It \(stay)"
        case let count?:
            return "\(count) paired devices will lose remote access to this Mac. They \(stay)"
        }
    }
}

func tailnetSignOutFailureLine(_ failure: TailnetSignOutError) -> String {
    switch failure {
    case .logoutFailed:
        "Vetro signed out on this Mac, but the admin console still lists it. Remove it there."
    case .stateFilesRemain:
        "Vetro couldn’t delete the Tailscale sign-in. Sign out again."
    case .nodeIDsRemain(SystemKeychainRecordBackend.savedByANewerVersion):
        HostErrorNotice.savedByANewerVersion.message
    case .nodeIDsRemain:
        "Vetro couldn’t update the paired devices. Sign out again."
    }
}

extension TailnetExpiryHint {
    var title: String {
        daysLeft == 1 ? "Sign-in expires in 1 day" : "Sign-in expires in \(daysLeft) days"
    }
}

enum TailnetNodeNameDraft: Equatable, Sendable {
    case unchanged
    case invalid
    case valid(TailnetNodeName)
}

func parseTailnetNodeNameDraft(_ draft: String, current: TailnetNodeName) -> TailnetNodeNameDraft {
    let trimmed = draft.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasSuffix("-vetro"), let name = try? TailnetNodeName(validating: trimmed) else {
        return .invalid
    }
    return name == current ? .unchanged : .valid(name)
}

struct HostRemoteSetupState {
    var nodeState: TailnetNodeState = .stopped
    var status: TailnetNodeStatus?
    var visiblePages = 0
    var hasStalled = false
    var isStoppedByTheOwner = false
    var signInPage: TailnetSignInPage = .notAsked
    var lastJoin: TailnetJoin?
    var signOutConfirmation: TailnetSignOutConfirmation?
    var signOutFailure: TailnetSignOutError?
    var signOutsInProgress = 0

    var isPageVisible: Bool {
        visiblePages > 0
    }

    var shownState: TailnetNodeState {
        switch nodeState {
        case .stopped, .starting: hasStalled ? .failed(.controlUnreachable) : nodeState
        case .signedOut, .awaitingLogin, .awaitingApproval, .running, .failed: nodeState
        }
    }

    var runningStatus: TailnetNodeStatus? {
        nodeState.runningNode == nil ? nil : status
    }

    var openedSignInURL: URL? {
        guard case let .opened(signInURL) = signInPage else {
            return nil
        }
        return signInURL
    }
}
