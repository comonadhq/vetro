import Foundation
import NetworkAdapters
import TransportCore

struct WayAddress: Equatable, Identifiable, Sendable {
    let route: TransportRoute
    var status: RouteDiagnosticStatus?
    var unixSecondsAdded: Int64?

    var id: String {
        route.canonicalString
    }

    var way: MacWay {
        MacWay(route)
    }

    var result: RouteDiagnosticResult? {
        status.map { RouteDiagnosticResult(route: route, status: $0) }
    }

    var added: LocalizedStringResource? {
        guard let unixSecondsAdded else {
            return nil
        }
        let date = Date(timeIntervalSince1970: TimeInterval(unixSecondsAdded))
        return "Added \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    fileprivate var tunnel: String? {
        if case let .cloudflareNamedTunnel(hostname) = route { hostname } else { nil }
    }
}

enum WayStep: Equatable, Sendable {
    case setUp
    case tailscale(TailnetJoinAction)
    case cloudflare(hostname: String)
}

enum WaysCheck: Equatable, Sendable {
    case notYet
    case running
    case ended
}

struct MacWaysFacts: Equatable, Sendable {
    let hostName: String
    let addresses: [WayAddress]
    var nearby: RouteDiagnosticStatus?
    var reach = TailnetReach.lanOnly
    var isStalled = false
    var inUse: MacWay?
    var state = MacState.checking
    var network: NetworkPathKind?
    var check = WaysCheck.notYet

    func statuses(of way: MacWay) -> [RouteDiagnosticStatus] {
        let own = addresses.filter { $0.way == way }.compactMap(\.status)
        return way == .wifi ? own + [nearby].compactMap(\.self) : own
    }

    fileprivate var tunnelOfTheSignIn: String? {
        addresses.compactMap(\.result?.cloudflareSignInHostname).first ?? addresses.compactMap(\.tunnel).first
    }

    fileprivate func isAwake(over way: MacWay) -> Bool {
        inUse == way || statuses(of: way).contains { MacAnswer($0) == .awake }
    }
}

enum WayFinding: Equatable, Sendable {
    case notSetUp
    case inUse
    case answers(milliseconds: Int)
    case asks(TailnetReachSummary)
    case looking
    case fails(RouteDiagnosticStatus)
    case unknown

    init(_ way: MacWay, in facts: MacWaysFacts) {
        let addresses = facts.addresses.filter { $0.way == way }
        let statuses = facts.statuses(of: way)
        if facts.inUse == way {
            self = .inUse
        } else if let fastest = statuses.compactMap(\.latencyMs).min() {
            self = .answers(milliseconds: fastest)
        } else if addresses.isEmpty, statuses.isEmpty {
            self = .notSetUp
        } else if way == .tailscale, let wait = Self(waitOf: facts) {
            self = wait
        } else if facts.check == .running, addresses.contains(where: { $0.status == nil }) {
            self = .looking
        } else if let status = statuses.max(by: { $0.weight < $1.weight }) {
            self = .fails(status)
        } else {
            self = .unknown
        }
    }

    private init?(waitOf facts: MacWaysFacts) {
        switch facts.reach {
        case .lanOnly, .findingRoute, .ready, .connected:
            return nil
        case .contactingTailscale where !facts.isStalled:
            self = .looking
        case .contactingTailscale, .turnOn, .signIn, .renew, .finishSignIn, .awaitingApproval, .wrongAccount,
             .offline, .failed:
            self = .asks(TailnetReachSummary(
                reach: facts.reach,
                hostName: facts.hostName,
                isStalled: facts.isStalled
            ))
        }
    }
}

struct MacWayRow: Equatable, Identifiable, Sendable {
    let way: MacWay
    let state: WayState?
    let word: LocalizedStringResource?
    let line: LocalizedStringResource
    let step: WayStep?
    let addresses: [WayAddress]
    let routeToUse: TransportRoute?

    var id: MacWay {
        way
    }

    init(_ way: MacWay, in facts: MacWaysFacts) {
        let finding = WayFinding(way, in: facts)
        let addresses = facts.addresses.filter { $0.way == way }
        self.way = way
        self.addresses = addresses
        step = Self.step(of: way, finding: finding, in: facts)
        var routeToUse: TransportRoute?
        switch finding {
        case .notSetUp:
            (state, word, line) = (.notSetUp, WayState.notSetUp.word, way.line)
        case .inUse:
            (state, word, line) = (.works, "Connected", way.connectedLine)
        case let .answers(milliseconds):
            let answer = RouteDiagnosticStatus.reachable(latencyMs: milliseconds)
            (state, word, line) = (.works, answer.localizedBadgeTitle, way.line)
            routeToUse = addresses.first { $0.status?.isReachable == true }?.route
        case let .asks(summary):
            (state, word, line) = (.broken, nil, summary.line)
        case .looking:
            (state, word, line) = (.looking, nil, way.line)
        case let .fails(status):
            (state, word, line) = (.broken, status.localizedBadgeTitle, Self.line(of: status, over: way, in: facts))
        case .unknown:
            (state, word, line) = (nil, nil, way.line)
        }
        self.routeToUse = routeToUse
    }

    private static func step(of way: MacWay, finding: WayFinding, in facts: MacWaysFacts) -> WayStep? {
        let tunnel = facts.tunnelOfTheSignIn
        switch (way, finding) {
        case (.wifi, _):
            return nil
        case (.cloudflare, _):
            return tunnel.map { .cloudflare(hostname: $0) }
        case (.tailscale, .notSetUp):
            return AwayStep(reach: facts.reach, hasCloudflare: tunnel != nil) == .setUpMac ? .setUp : nil
        case let (.tailscale, .asks(summary)):
            return summary.action.flatMap { $0 == .retry ? nil : .tailscale($0) }
        case (.tailscale, .inUse), (.tailscale, .answers), (.tailscale, .looking), (.tailscale, .fails),
             (.tailscale, .unknown):
            return nil
        }
    }

    private static func line(
        of status: RouteDiagnosticStatus,
        over way: MacWay,
        in facts: MacWaysFacts
    ) -> LocalizedStringResource {
        if status == .authFailed(.cloudflareAccessSignInRequired) {
            return MacState.missed(.needsSignIn).line
        }
        if way == .wifi, case .unreachable = status, MacAnswer(status) == .missed(.noAnswer) {
            let isAwake = MacWay.allCases.contains { $0 != .wifi && facts.isAwake(over: $0) }
            let reason = isAwake
                ? MissedMac.awayFromItsWiFi
                : MissedMac.noAnswer.named(isOnlyLocal: true, network: facts.network)
            return MacState.missed(reason).line
        }
        return status.localizedDetail ?? way.line
    }
}

enum WaysOutlook: Equatable, Sendable {
    case inUse(MacWay)
    case opens(MacWay)
    case noNetwork
    case noAddress
    case asleep
    case checking
    case notStarted
    case closed

    var state: WayState {
        switch self {
        case .inUse, .opens: .works
        case .checking: .looking
        case .noAddress: .notSetUp
        case .noNetwork, .asleep, .notStarted, .closed: .broken
        }
    }

    var sentence: LocalizedStringResource {
        switch self {
        case let .inUse(way): way.connectedLine
        case let .opens(way): "Opens from here with \(String(localized: way.name))"
        case .noNetwork: MacState.missed(.noNetwork).line
        case .noAddress: "This Mac has no saved address. Pair it again."
        case .asleep: "This Mac is asleep. Vetro checks it only when you ask."
        case .checking: "Checking each way to this Mac…"
        case .notStarted: "The check did not start. Try again."
        case .closed: "Does not open from here now"
        }
    }
}

struct MacWays: Equatable, Sendable {
    let rows: [MacWayRow]
    let shownWay: MacWay
    let outlook: WaysOutlook
    let isChecking: Bool

    init(_ facts: MacWaysFacts) {
        rows = MacWay.allCases.map { MacWayRow($0, in: facts) }
        let best = facts.inUse ?? rows.first { $0.state == .works }?.way
        let looking = rows.first { $0.state == .looking }?.way
        shownWay = best ?? looking ?? facts.addresses.first?.way ?? .wifi
        outlook = Self.outlook(best: best, isLooking: looking != nil, facts: facts)
        isChecking = facts.check == .running
    }

    private static func outlook(best: MacWay?, isLooking: Bool, facts: MacWaysFacts) -> WaysOutlook {
        if let best {
            return best == facts.inUse ? .inUse(best) : .opens(best)
        }
        if facts.state == .missed(.noNetwork) {
            return .noNetwork
        }
        if facts.addresses.isEmpty, facts.nearby == nil {
            return .noAddress
        }
        if case .known(.asleep, _) = facts.state, facts.check == .notYet {
            return .asleep
        }
        if facts.check != .ended || isLooking {
            return .checking
        }
        return MacWay.allCases.allSatisfy { facts.statuses(of: $0).isEmpty } ? .notStarted : .closed
    }
}

struct WayCheckReason: Equatable {
    let endpoints: [String]
    let network: NetworkPathSnapshot?
    let isTailscaleRunning: Bool
    let isActive: Bool
    let isPageOpen: Bool
    let isAsleep: Bool

    var isDue: Bool {
        isActive && !isPageOpen && !isAsleep && !endpoints.isEmpty && network?.isSatisfied != false
    }
}

private extension RouteDiagnosticStatus {
    var latencyMs: Int? {
        if case let .reachable(latencyMs) = self { latencyMs } else { nil }
    }

    var weight: Int {
        switch MacAnswer(self) {
        case .awake: Int.max
        case let .missed(reason): reason.rawValue
        }
    }
}
