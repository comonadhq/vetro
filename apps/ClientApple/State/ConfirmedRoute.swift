import Foundation
import NetworkAdapters
import TransportCore

struct MacProbe {
    var answer = MacAnswer.missed(.noAnswer)
    var isLocal = false
    var reachable: TransportRoute?
    var latencyMs: Int?
    var results: [RouteDiagnosticResult] = []

    mutating func record(_ result: RouteDiagnosticResult) {
        results.append(result)
        answer = .best(answer, MacAnswer(result.status))
        isLocal = answer == .awake && result.route.isLocalNetwork
        reachable = result.status.isReachable ? result.route : nil
        latencyMs = if case let .reachable(latency) = result.status { latency } else { nil }
    }
}

extension MacProbe {
    init(_ results: [RouteDiagnosticResult]) {
        self.init()
        for result in results where answer != .awake {
            record(result)
        }
    }
}

struct ConfirmedRoute {
    let route: TransportRoute
    let at: Int64
    private let endpoints: [String]
    private let stableNodeID: String?

    init(route: TransportRoute, at: Int64, host: PairedHostRecord) {
        self.route = route
        self.at = at
        endpoints = host.endpoints
        stableNodeID = host.stableNodeID
    }

    func matches(_ host: PairedHostRecord, now: Int64) -> Bool {
        endpoints == host.endpoints && stableNodeID == host.stableNodeID
            && MacFact(condition: .awake, atUnixSeconds: at).isFresh(at: now)
    }
}

struct RouteGuide: Equatable {
    let route: TransportRoute
    var peer: TailnetPeerPath?
    var readAt: Date?
    var dual: Bool { route.usesDualWebSocket }

    @MainActor var expires: Date? {
        readAt?.addingTimeInterval(WorkspaceStore.tailnetStatusFreshnessSeconds)
    }

    @MainActor func path(at now: Date) -> TailnetPeerPath? {
        guard let readAt, let expires, readAt <= now, now < expires else { return nil }
        switch peer {
        case .direct, .peerRelay, .relay: return peer
        case .idle, .offline, nil: return nil
        }
    }
}

extension WorkspaceStore {
    func lobbyRoute(for host: PairedHostRecord) -> TransportRoute? {
        let key = host.publicKeyHex
        guard hasNetwork, !firstScreen.refusals.contains(key) else { return nil }
        if connectionState.isConnected, activeConnectedHostPublicKeyHex == key { return activeTransportRoute }
        guard let answer = firstScreen.routes[key], answer.matches(host, now: clock()),
              case let .known(condition, _) = macState(of: host), condition != .asleep else { return nil }
        return answer.route
    }

    func lobbyGuide(for host: PairedHostRecord) -> RouteGuide? {
        lobbyRoute(for: host).map { routeGuide($0, for: host) }
    }

    func routeGuide(_ result: RouteDiagnosticResult, for host: PairedHostRecord) -> RouteGuide? {
        guard result.status.isReachable, hasNetwork else { return nil }
        return routeGuide(result.route, for: host)
    }

    func routeGuide(_ route: TransportRoute, for host: PairedHostRecord) -> RouteGuide {
        guard case let .tailnet(address) = route, let status = tailnetStatus,
              let peer = status.peer(stableNodeID: host.stableNodeID, route: address),
              host.stableNodeID == nil || host.stableNodeID == peer.stableNodeID.rawValue else {
            return RouteGuide(route: route)
        }
        return RouteGuide(route: route, peer: peer.path, readAt: status.readAt)
    }
}
