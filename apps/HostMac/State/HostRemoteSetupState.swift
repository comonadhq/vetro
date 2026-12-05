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
            "Start Hosting"
        case .signIn:
            "Sign in to your tailnet"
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
        RemoteSetupStep(line: "Starts when hosting starts", action: .startHosting, showsProgress: false)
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
            line: "Vetro cannot reach Tailscale. Check the internet connection.",
            action: .retry,
            showsProgress: false
        )
    case .failed(.stateUnreadable):
        RemoteSetupStep(line: "Vetro cannot read the saved tailnet state.", action: .signInAgain, showsProgress: false)
    case .failed(.library):
        RemoteSetupStep(line: "The tailnet node stopped. Try again.", action: .retry, showsProgress: false)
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
        RemoteSetupRow(title: "Tailnet address", value: address),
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
}

struct RemoteSetupPairedClientRow: Equatable, Identifiable, Sendable {
    let id: String
    let deviceName: String
    let nodeName: String?
    let pathWord: String?
}

func remoteSetupPairedClientRows(
    peers: [PairedPeer],
    status: TailnetNodeStatus?
) -> [RemoteSetupPairedClientRow] {
    peers.map { peer in
        guard let nodeID = peer.tailnetNodeID, let status else {
            return RemoteSetupPairedClientRow(
                id: peer.publicKeyHex,
                deviceName: peer.name,
                nodeName: nil,
                pathWord: nil
            )
        }
        guard let peerStatus = status.peers.first(where: { $0.stableNodeID == nodeID }) else {
            return RemoteSetupPairedClientRow(
                id: peer.publicKeyHex,
                deviceName: peer.name,
                nodeName: nil,
                pathWord: TailnetPeerPath.offline.word
            )
        }
        return RemoteSetupPairedClientRow(
            id: peer.publicKeyHex,
            deviceName: peer.name,
            nodeName: tailnetPeerNodeName(peerStatus),
            pathWord: classifyPeerPath(peerStatus.pathInput).word
        )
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

func pairingTicketFractionRemaining(expiresAtUnixSeconds: Int64, nowUnixSeconds: Int64) -> Double {
    let remaining = Double(expiresAtUnixSeconds - nowUnixSeconds) / Double(PairingTicket.defaultTTLSeconds)
    return min(1, max(0, remaining))
}

extension TailnetNodeState {
    var runningNode: TailnetSelf? {
        guard case let .running(node) = self else {
            return nil
        }
        return node
    }

    func expiredWhenSignInIsStored(_ hasStoredSignIn: Bool) -> TailnetNodeState {
        guard hasStoredSignIn else {
            return self
        }
        switch self {
        case .signedOut:
            return .signedOut(.keyExpired)
        case let .awaitingLogin(signInURL, _):
            return .awaitingLogin(signInURL, reason: .keyExpired)
        case .stopped, .starting, .awaitingApproval, .running, .failed:
            return self
        }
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
    let remoteClientCount: Int

    init(pairedPeers: [PairedPeer]) {
        remoteClientCount = pairedPeers.count(where: { $0.tailnetNodeID != nil })
    }

    var message: String {
        let stay = "stay paired and still connect on the same Wi-Fi."
        switch remoteClientCount {
        case 0:
            return "No paired device uses remote access. Each device stays paired."
        case 1:
            return "1 paired device will lose remote access to this Mac. It \(stay)"
        default:
            return "\(remoteClientCount) paired devices will lose remote access to this Mac. They \(stay)"
        }
    }
}

func tailnetSignOutFailureLine(_ failure: TailnetSignOutError) -> String {
    switch failure {
    case .logoutFailed:
        "Vetro signed out on this Mac, but the admin console still lists it. Remove it there."
    case .stateFilesRemain:
        "Vetro could not remove the saved tailnet state. Sign out again."
    case .nodeIDsRemain:
        "Vetro could not update the paired devices. Sign out again."
    }
}

struct TailnetExpiryHint: Equatable, Sendable {
    static let window: TimeInterval = 14 * 86400

    let daysLeft: Int

    var title: String {
        daysLeft == 1 ? "Sign-in expires in 1 day" : "Sign-in expires in \(daysLeft) days"
    }
}

func tailnetExpiryHint(keyExpiry: Date?, now: Date) -> TailnetExpiryHint? {
    guard let secondsLeft = keyExpiry?.timeIntervalSince(now),
          secondsLeft > 0,
          secondsLeft <= TailnetExpiryHint.window
    else {
        return nil
    }
    return TailnetExpiryHint(daysLeft: max(1, Int((secondsLeft / 86400).rounded())))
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
    var isWindowVisible = false
    var signInPage: TailnetSignInPage = .notAsked
    var lastJoin: TailnetJoin?
    var signOutConfirmation: TailnetSignOutConfirmation?
    var signOutFailure: TailnetSignOutError?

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
