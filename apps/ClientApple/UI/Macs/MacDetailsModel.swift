import Foundation
import TransportCore

enum MacDeviceKind: String, CaseIterable, Identifiable, Sendable {
    static let storagePrefix = "uk.co.comonad.vetro.client.macKind."

    case laptop
    case desktop
    case mini
    case studio

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .laptop: "MacBook"
        case .desktop: "Desktop Mac"
        case .mini: "Mac mini"
        case .studio: "Mac Studio"
        }
    }

    var systemImage: String {
        switch self {
        case .laptop: "laptopcomputer"
        case .desktop: "desktopcomputer"
        case .mini: "macmini.fill"
        case .studio: "macstudio.fill"
        }
    }

    static func inferred(from hostName: String) -> Self {
        let lower = hostName.lowercased()
        if lower.contains("macbook") || lower.contains("laptop") || lower.contains("air") {
            return .laptop
        }
        if lower.contains("mini") {
            return .mini
        }
        if lower.contains("studio") {
            return .studio
        }
        return .desktop
    }

    static func resolve(
        for host: PairedHostRecord,
        defaults: UserDefaults = .standard
    ) -> Self {
        if let raw = defaults.string(forKey: storagePrefix + host.publicKeyHex),
           let stored = Self(rawValue: raw) {
            return stored
        }
        return inferred(from: host.hostName)
    }

    static func save(
        _ kind: Self,
        for host: PairedHostRecord,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(kind.rawValue, forKey: storagePrefix + host.publicKeyHex)
    }

    static func forget(_ host: PairedHostRecord, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storagePrefix + host.publicKeyHex)
    }
}

struct MacRouteStatusRow: Equatable, Identifiable, Sendable {
    let route: TransportRoute
    let title: LocalizedStringResource
    let address: String
    let stateWord: LocalizedStringResource
    let systemImage: String
    let tint: KitTint
    let unixSecondsAdded: Int64?

    var added: LocalizedStringResource? {
        guard let unixSecondsAdded else {
            return nil
        }
        let date = Date(timeIntervalSince1970: TimeInterval(unixSecondsAdded))
        return "Added \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    var id: String {
        route.canonicalString
    }
}

struct MacReachRow: Equatable {
    let title: LocalizedStringResource
    let line: LocalizedStringResource?
    let isReady: Bool

    var routeWord: LocalizedStringResource {
        isReady ? title : "Saved"
    }

    init?(reach: TailnetReach, state: MacState, hostName: String) {
        guard reach == .ready || reach == .connected else {
            return nil
        }
        switch state {
        case .missed(.noNetwork):
            title = state.shortLine(isNetworkCardShown: true)
            line = nil
            isReady = false
        case .missed(.outOfReach), .missed(.noAnswer):
            title = "Signed in to Tailscale"
            line = nil
            isReady = false
        case .known, .checking, .missed(.refused), .missed(.needsSignIn):
            let summary = TailnetReachSummary(reach: reach, hostName: hostName)
            title = summary.word
            line = summary.line
            isReady = true
        }
    }
}

struct MacRemovalConfirmationState: Equatable, Sendable {
    private(set) var pendingHost: PairedHostRecord?

    mutating func requestRemoval(of host: PairedHostRecord) {
        pendingHost = host
    }

    mutating func cancel() {
        pendingHost = nil
    }

    mutating func takePendingHost() -> PairedHostRecord? {
        guard let host = pendingHost else {
            return nil
        }
        pendingHost = nil
        return host
    }
}

extension TransportRoute {
    var shownAddress: String {
        switch self {
        case let .localNetwork(host, port): "\(host):\(port)"
        case let .tailnet(route): route.magicDNSName
        case let .cloudflareNamedTunnel(hostname): hostname
        case let .cloudflareQuickTunnel(url): url
        }
    }
}

enum MacDetailsModel {
    @MainActor
    static func routeRows(for host: PairedHostRecord, in store: WorkspaceStore) -> [MacRouteStatusRow] {
        let reach = store.tailnetReach(for: host)
        let reachRow = MacReachRow(reach: reach, state: store.macState(of: host), hostName: host.hostName)
        return host.parsedRoutes.map { route in
            switch route {
            case .localNetwork:
                MacRouteStatusRow(
                    route: route,
                    title: "Local Network",
                    address: route.shownAddress,
                    stateWord: "Saved",
                    systemImage: "wifi",
                    tint: .blue,
                    unixSecondsAdded: host.timeAdded(of: route)
                )
            case .tailnet:
                MacRouteStatusRow(
                    route: route,
                    title: "Tailscale",
                    address: route.shownAddress,
                    stateWord: reachRow?.routeWord
                        ?? TailnetReachSummary(reach: reach, hostName: host.hostName).word,
                    systemImage: "point.3.connected.trianglepath.dotted",
                    tint: .teal,
                    unixSecondsAdded: host.timeAdded(of: route)
                )
            case .cloudflareNamedTunnel:
                MacRouteStatusRow(
                    route: route,
                    title: "Cloudflare Tunnel",
                    address: route.shownAddress,
                    stateWord: "Saved",
                    systemImage: "cloud.fill",
                    tint: .orange,
                    unixSecondsAdded: host.timeAdded(of: route)
                )
            case .cloudflareQuickTunnel:
                MacRouteStatusRow(
                    route: route,
                    title: "Quick Tunnel",
                    address: route.shownAddress,
                    stateWord: "Saved",
                    systemImage: "cloud.fill",
                    tint: .indigo,
                    unixSecondsAdded: host.timeAdded(of: route)
                )
            }
        }
    }
}
