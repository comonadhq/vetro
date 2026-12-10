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
}

struct MacRouteStatusRow: Equatable, Identifiable, Sendable {
    let route: TransportRoute
    let title: LocalizedStringResource
    let address: String
    let stateWord: LocalizedStringResource
    let systemImage: String
    let tint: KitTint

    var id: String {
        route.canonicalString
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

enum MacDetailsModel {
    @MainActor
    static func routeRows(for host: PairedHostRecord, in store: WorkspaceStore) -> [MacRouteStatusRow] {
        let reach = store.tailnetReach(for: host)
        return host.parsedRoutes.map { route in
            switch route {
            case let .localNetwork(hostAddress, port):
                MacRouteStatusRow(
                    route: route,
                    title: "Local Network",
                    address: "\(hostAddress):\(port)",
                    stateWord: "Saved",
                    systemImage: "wifi",
                    tint: .blue
                )
            case let .tailnet(tailnetRoute):
                MacRouteStatusRow(
                    route: route,
                    title: "Tailscale",
                    address: tailnetRoute.magicDNSName,
                    stateWord: TailnetReachSummary(reach: reach, hostName: host.hostName).word,
                    systemImage: "point.3.connected.trianglepath.dotted",
                    tint: .teal
                )
            case let .cloudflareNamedTunnel(hostname):
                MacRouteStatusRow(
                    route: route,
                    title: "Cloudflare Tunnel",
                    address: hostname,
                    stateWord: cloudflareStateWord(for: route, host: host, in: store),
                    systemImage: "cloud.fill",
                    tint: .orange
                )
            case let .cloudflareQuickTunnel(url):
                MacRouteStatusRow(
                    route: route,
                    title: "Quick Tunnel",
                    address: url,
                    stateWord: cloudflareStateWord(for: route, host: host, in: store),
                    systemImage: "cloud.fill",
                    tint: .indigo
                )
            }
        }
    }

    @MainActor
    static func handleGroupSelection(
        _ selectedGroupID: String,
        for host: PairedHostRecord,
        in store: WorkspaceStore,
        onUpgrade: (UpgradePromptReason) -> Void
    ) -> Task<Void, Never>? {
        guard store.entitlementSnapshot.canManageDeviceGroups else {
            onUpgrade(.deviceGroups)
            return nil
        }
        let target: String? = selectedGroupID.isEmpty ? nil : selectedGroupID
        return Task { await store.assignHost(host, toGroupID: target) }
    }

    @MainActor
    private static func cloudflareStateWord(
        for route: TransportRoute,
        host: PairedHostRecord,
        in store: WorkspaceStore
    ) -> LocalizedStringResource {
        switch store.access(to: host, over: route) {
        case .allowed:
            "Saved"
        case .needsPersonal:
            "Vetro Personal"
        }
    }
}
