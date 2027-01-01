import CoreProtocol
import Foundation
import NetworkAdapters
import TransportCore

enum WakeReach: Equatable, Sendable {
    case fromHere
    case onTheSameNetwork
    case atTheMac
}

enum SessionEndAction: Equatable, Sendable {
    case wake
    case connect
    case scanCode
    case signInToCloudflare
    case tailscale(TailnetJoinAction)

    var title: LocalizedStringResource {
        switch self {
        case .wake: "Wake Mac"
        case .connect: "Connect Again"
        case .scanCode: "Scan the Code"
        case .signInToCloudflare: "Cloudflare Sign-In"
        case let .tailscale(step): step.title
        }
    }
}

struct EndCard: Equatable, Sendable {
    let title: LocalizedStringResource?
    let line: LocalizedStringResource
    let action: SessionEndAction?
}

struct EndedSession: Equatable, Sendable {
    let end: SessionEnd
    let macName: String
    let hostPublicKeyHex: String?

    var spokenSentence: String {
        let message = String(localized: end.message(macName: macName))
        return end.title(macName: macName) == nil ? "\(macName), \(message)" : message
    }

    func isOf(hostID: UUID) -> Bool {
        hostPublicKeyHex.map { WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0) == hostID } ?? false
    }
}

struct FailedConnection: Equatable, Sendable {
    enum Reply: Equatable, Sendable {
        case ofTheMac
        case silence
        case other
    }

    static let noAddress = Self(text: ConnectionProblem.noAddress, action: .scanCode, reply: .other)

    let text: LocalizedStringResource
    let action: SessionEndAction?
    let reply: Reply

    private init(text: LocalizedStringResource, action: SessionEndAction?, reply: Reply) {
        self.text = text
        self.action = action
        self.reply = reply
    }

    init(_ status: RouteDiagnosticStatus) {
        self.init(text: Self.text(of: status), action: Self.action(after: status), reply: Self.reply(to: status))
    }

    init?(_ error: any Error) {
        switch error {
        case let error as NetworkAdapterError:
            self.init(ConnectionCheckEngine.status(of: error))
        case ClientPairingError.transportFailed(ConnectionProblem.noAddress):
            self = .noAddress
        case ClientPairingError.transportFailed, ClientPairingError.unreached:
            self.init(.unreachable(.timedOut))
        default:
            return nil
        }
    }

    private static func text(of status: RouteDiagnosticStatus) -> LocalizedStringResource {
        status == .authFailed(.cloudflareAccessSignInRequired)
            ? "Cloudflare needs a sign-in. Sign in to open this Mac."
            : status.localizedDetail ?? ConnectionProblem.network
    }

    private static func action(after status: RouteDiagnosticStatus) -> SessionEndAction? {
        switch status {
        case .authFailed(.hostRejectedClientKey): .scanCode
        case .authFailed(.cloudflareAccessSignInRequired), .authFailed(.cloudflareAccessDenied): .signInToCloudflare
        case .peerDeniedByHost: .tailscale(.useAnotherAccount)
        case .authFailed(.hostIdentityMismatch), .unreachable(.quickTunnelExpired): nil
        case .reachable, .authFailed(.quickTunnelApprovalDenied), .unreachable: .connect
        }
    }

    private static func reply(to status: RouteDiagnosticStatus) -> Reply {
        guard MacAnswer(status) != .awake else {
            return .ofTheMac
        }
        return switch status {
        case .unreachable(.timedOut), .unreachable(.connectionFailed), .unreachable(.transportError),
             .unreachable(.hostResolutionFailed), .unreachable(.tailnetNodeNotRunning),
             .unreachable(.dualWSSProberNotConfigured):
            .silence
        case .reachable, .authFailed, .peerDeniedByHost, .unreachable:
            .other
        }
    }
}

enum SessionEnd: Equatable, Sendable {
    case macSlept
    case macAppClosed
    case sharingOff
    case macAppUpdates
    case updateNotFinished
    case accessRefused
    case deviceDataUnavailable
    case notConnected(FailedConnection)

    static let accessRemoved = Self(.authFailed(.hostRejectedClientKey))
    static let deniedByCloudflare = Self(.authFailed(.cloudflareAccessDenied))
    static let macBusy = Self(.unreachable(.hostBusy))
    static let networkFailed = Self(.unreachable(.connectionFailed(detail: "")))
    static let signInNeeded = Self(.authFailed(.cloudflareAccessSignInRequired))
    static let unreadableAnswer = Self(.unreachable(.differentAppVersion))

    var isAnswer: Bool {
        guard case let .notConnected(failure) = self else {
            return false
        }
        return failure.reply != .silence
    }

    init(_ status: RouteDiagnosticStatus) {
        self = .notConnected(FailedConnection(status))
    }

    init(_ reason: RevokeSessionReason) {
        self = switch reason {
        case .peerRevoked: .accessRemoved
        case .hostSleeping: .macSlept
        case .hostStopped: .sharingOff
        case .sessionPreempted: .macBusy
        case .policyDenied: .accessRefused
        case .hostUpdating: .macAppUpdates
        case .hostQuit: .macAppClosed
        }
    }

    func message(macName: String) -> LocalizedStringResource {
        title(macName: macName) ?? nextStep(wake: .atTheMac)
    }

    func title(macName: String) -> LocalizedStringResource? {
        switch self {
        case .macSlept: "\(macName) went to sleep."
        case .macAppClosed: "Vetro closed on \(macName)."
        case .sharingOff: "Sharing is off on \(macName)."
        case .macAppUpdates: "Vetro restarts on \(macName) for an update."
        case .updateNotFinished: "Vetro on \(macName) did not return after the update."
        case .accessRefused: "\(macName) refused the connection."
        case .deviceDataUnavailable, .notConnected: nil
        }
    }

    func nextStep(wake: WakeReach) -> LocalizedStringResource {
        switch self {
        case .macSlept: Self.wakeStep(wake)
        case .macAppClosed: "Open Vetro on the Mac to connect again."
        case .sharingOff: "Turn it on in Vetro on the Mac."
        case .macAppUpdates: "Connect again in a minute."
        case .updateNotFinished: "Connect again. The Mac can need more time."
        case .accessRefused: "Check who can connect in Vetro on the Mac."
        case .deviceDataUnavailable: SavedDataProblem.ofThisDevice
        case let .notConnected(failure): failure.text
        }
    }

    private static func wakeStep(_ wake: WakeReach) -> LocalizedStringResource {
        switch wake {
        case .fromHere: "Wake it from here. This works on the network of the Mac."
        case .onTheSameNetwork: "Join the network of the Mac to wake it from here."
        case .atTheMac:
            """
            Press a key on the Mac to wake it. To keep it awake, turn on Stay Awake for Your Phone in Vetro there.
            """
        }
    }

    func action(wake: WakeReach) -> SessionEndAction? {
        switch self {
        case .macSlept: wake == .fromHere ? .wake : .connect
        case .macAppClosed, .sharingOff, .accessRefused, .macAppUpdates, .updateNotFinished, .deviceDataUnavailable:
            .connect
        case let .notConnected(failure): failure.action
        }
    }

    func card(macName: String, wake: WakeReach, reach: TailnetReach) -> EndCard {
        let own = EndCard(title: title(macName: macName), line: nextStep(wake: wake), action: action(wake: wake))
        guard case let .notConnected(failure) = self, failure.reply == .silence else {
            return own
        }
        let way = TailnetReachSummary(reach: reach, hostName: macName)
        return switch way.action {
        case nil: own
        case .retry?: EndCard(title: nil, line: way.line, action: .connect)
        case let step?: EndCard(title: nil, line: way.line, action: .tailscale(step))
        }
    }

    var lastWordOfTheMac: MacLastWord {
        switch self {
        case .macSlept: .macSleeps
        case .macAppUpdates, .updateNotFinished, .deviceDataUnavailable: .lost
        case .macAppClosed, .sharingOff, .accessRefused: .closed
        case let .notConnected(failure): failure.reply == .ofTheMac ? .closed : .lost
        }
    }

    var refusesThisDevice: Bool {
        [.accessRemoved, .accessRefused].contains(self)
    }

    var isOverWhenTheMacAnswers: Bool {
        switch self {
        case .macSlept, .macAppClosed, .sharingOff, .macAppUpdates, .updateNotFinished, .deviceDataUnavailable: true
        case .accessRefused: false
        case let .notConnected(failure): failure.reply != .ofTheMac
        }
    }

    var systemImage: String {
        switch self {
        case .macSlept: "moon.zzz.fill"
        case .macAppClosed: "macwindow"
        case .sharingOff: "rectangle.on.rectangle.slash"
        case .macAppUpdates, .updateNotFinished: "arrow.triangle.2.circlepath"
        case .accessRefused: "hand.raised.fill"
        case .deviceDataUnavailable, .notConnected: "exclamationmark.triangle.fill"
        }
    }
}

extension WorkspaceStore {
    var macDisplayName: String {
        switch connectionState {
        case let .connected(hostName, _, _), let .connecting(hostName), let .reconnecting(hostName):
            hostName
        case .disconnected, .pairing, .failed:
            pendingConnectAttempt?.hostName ?? "Mac"
        }
    }

    func showSessionEnd(_ end: SessionEnd, of record: PairedHostRecord) {
        if end == .macSlept, !isKnownAsleep(record) {
            recordWidgetHostPowerState(forHostPublicKeyHex: record.publicKeyHex, powerState: .asleep)
        }
        lastErrorMessage = nil
        if case .notConnected = end, macState(of: record) == .missed(.awayFromItsWiFi) {
            away.askedNow.insert(record.publicKeyHex)
            return
        }
        let ended = EndedSession(end: end, macName: record.hostName, hostPublicKeyHex: record.publicKeyHex)
        noteRefusal(ended)
        endedSession = ended
    }

    func endOfFailedConnection(_ error: any Error, to record: PairedHostRecord) -> SessionEnd? {
        guard let failure = FailedConnection(error), let answer = MacAnswer(connectFailure: error) else {
            return nil
        }
        let seenAt = firstScreen.facts[record.publicKeyHex]?.atUnixSeconds
        noteAnswer(
            hasNetwork ? answer : .missed(.noNetwork),
            of: record.publicKeyHex,
            isOld: seenAt != pendingConnectAttempt?.macSeenAtUnixSeconds
        )
        guard hasNetwork else {
            return .networkFailed
        }
        let provesNothing = [.missed(.noAnswer), .missed(.outOfReach)].contains(answer)
        return provesNothing && isKnownAsleep(record) ? .macSlept : .notConnected(failure)
    }

    func closeCard(of end: SessionEnd, forMac publicKeyHex: String) {
        if endedSession?.end == end, endedSession?.hostPublicKeyHex == publicKeyHex {
            dismissCard()
        }
    }

    func closeCardOfAMacThatAnswers(_ publicKeyHex: String) {
        if let ended = endedSession, ended.hostPublicKeyHex == publicKeyHex, ended.end.isOverWhenTheMacAnswers {
            dismissCard()
        }
    }

    func dismissCard() {
        endedSession = nil
        if failoverStatus == .exhausted {
            cancelFailover()
        }
    }

    func triesAgain(after ended: EndedSession) -> Bool {
        failoverStatus == .exhausted && failoverTargetHost?.publicKeyHex == ended.hostPublicKeyHex
    }

    func isKnownAsleep(_ host: PairedHostRecord) -> Bool {
        let fact = firstScreen.facts[host.publicKeyHex]
        return fact?.condition == .asleep && fact?.isFresh(at: clock()) == true
    }

    func stopReconnecting() {
        let target = failoverStatus.isVisible ? failoverTargetHost : nil
        let end: SessionEnd = pendingHostUpdateReconnect == nil ? .networkFailed : .macAppUpdates
        cancelFailover()
        if let target {
            showSessionEnd(end, of: target)
        }
    }

    func wakeReach(of ended: EndedSession) -> WakeReach {
        guard canWakeMacs,
              let host = pairedHost(of: ended),
              host.localNetworkRoute != nil,
              block(of: .wakeMac, mac: host) == nil
        else {
            return .atTheMac
        }
        return currentHasLocalNetworkForWake() ? .fromHere : .onTheSameNetwork
    }

    func endCard(of ended: EndedSession) -> EndCard {
        ended.end.card(macName: ended.macName, wake: wakeReach(of: ended), reach: reachOfASilentMac(ended))
    }

    var hasTailscaleStepInEndCard: Bool {
        guard let endedSession, case .tailscale = endCard(of: endedSession).action else {
            return false
        }
        return true
    }

    private func reachOfASilentMac(_ ended: EndedSession) -> TailnetReach {
        guard let host = pairedHost(of: ended), host.cloudflareNamedRoute == nil, macState(of: host).isOutOfTouch else {
            return .lanOnly
        }
        return tailnetReach(for: host)
    }

    func run(
        _ action: SessionEndAction,
        for ended: EndedSession,
        onTailscale: (TailnetJoinAction) -> Void = { _ in }
    ) async {
        guard let host = pairedHost(of: ended) else {
            return
        }
        switch action {
        case .wake: _ = await wakeHost(host)
        case .connect: openMac(host)
        case .scanCode: pairingEntry = PairingEntry(macName: host.hostName)
        case .signInToCloudflare: openCloudflareSignIn(of: host)
        case let .tailscale(step): onTailscale(step)
        }
    }

    func openCloudflareSignIn(of host: PairedHostRecord) {
        guard let page = MacDetailsPage.signIn(to: host) else {
            showMac(host)
            return
        }
        openPage = .macDetailsPage(host, page)
    }

    func pairedHost(of ended: EndedSession) -> PairedHostRecord? {
        pairedHosts.first { $0.publicKeyHex == ended.hostPublicKeyHex }
    }
}

extension MacAnswer {
    init?(connectFailure error: any Error) {
        switch error {
        case let error as NetworkAdapterError: self = Self(ConnectionCheckEngine.status(of: error))
        case ClientPairingError.transportFailed, ClientPairingError.unreached: self = .missed(.noAnswer)
        default: return nil
        }
    }
}
