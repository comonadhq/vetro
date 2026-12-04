import Foundation
import NetworkAdapters
import TransportCore

enum TailscalePeerPolicyMode: String, CaseIterable, Equatable, Sendable {
    case anyPeer = "Any Tailnet Peer"
    case allowedLogins = "Allowed Logins"
    case allowedTags = "Allowed Tags"
}

extension HostSessionController {
    func refreshTailscaleRoute(expectedEpoch: UInt64? = nil) async {
        let epoch = expectedEpoch ?? hostingEpoch
        guard isHosting, listeningPort != nil, hostingEpoch == epoch else {
            return
        }
        guard let statusSource = tailnetSelfStatusSource else {
            clearTailnetAdvert(summary: "Unavailable")
            return
        }
        do {
            let status = try await statusSource.fetchSelfStatus()
            guard isHosting, hostingEpoch == epoch else {
                return
            }
            if let discovered = status.transportRoute() {
                tailscaleRoute = discovered
                tailscaleStableNodeID = status.stableNodeID
                tailscaleStatusSummary = discovered.canonicalString
            } else {
                clearTailnetAdvert(summary: status.isRunning ? "No tailnet name" : status.backendState)
            }
        } catch {
            guard isHosting, hostingEpoch == epoch else {
                return
            }
            clearTailnetAdvert(summary: "Not running")
        }
    }

    func clearTailnetAdvert(summary: String) {
        tailscaleRoute = nil
        tailscaleStableNodeID = nil
        tailscaleStatusSummary = summary
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy) async {
        tailscalePeerPolicy = policy
        syncTailscalePolicyDraft(from: policy)
        await server?.setTailscalePeerPolicy(policy)
    }

    func selectTailscalePolicyMode(_ nextMode: TailscalePeerPolicyMode) async {
        tailscalePolicyMode = nextMode
        if nextMode == .anyPeer {
            await setTailscalePeerPolicy(.anyOnlineTailnetPeer)
        }
    }

    static func parseTailscalePolicyFilterEntries(_ filterText: String) -> Set<String> {
        Set(
            filterText
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    var canApplyTailscalePeerPolicyDraft: Bool {
        switch tailscalePolicyMode {
        case .anyPeer:
            true
        case .allowedLogins, .allowedTags:
            !Self.parseTailscalePolicyFilterEntries(tailscalePolicyFilterText).isEmpty
        }
    }

    func applyTailscalePeerPolicyDraft(mode: TailscalePeerPolicyMode, filterText: String) async {
        let entries = Self.parseTailscalePolicyFilterEntries(filterText)
        let policy: TailscalePeerPolicy
        switch mode {
        case .anyPeer:
            policy = .anyOnlineTailnetPeer
        case .allowedLogins:
            guard !entries.isEmpty else {
                return
            }
            policy = .allowedLogins(entries)
        case .allowedTags:
            guard !entries.isEmpty else {
                return
            }
            policy = .allowedTags(entries)
        }
        await setTailscalePeerPolicy(policy)
    }

    func syncTailscalePolicyDraft(from policy: TailscalePeerPolicy) {
        switch policy {
        case .anyOnlineTailnetPeer:
            tailscalePolicyMode = .anyPeer
            tailscalePolicyFilterText = ""
        case let .allowedLogins(logins):
            tailscalePolicyMode = .allowedLogins
            tailscalePolicyFilterText = logins.sorted().joined(separator: ", ")
        case let .allowedTags(tags):
            tailscalePolicyMode = .allowedTags
            tailscalePolicyFilterText = tags.sorted().joined(separator: ", ")
        }
    }

    func buildPairingRoutes(advertisedHost: String?, port: UInt16) throws -> [TransportRoute] {
        var routes: [TransportRoute] = []
        if let advertisedHost, !advertisedHost.isEmpty {
            try routes.append(TransportRoute.parse("lan://\(formatAddressForURI(advertisedHost)):\(port)"))
        } else if let lanHost = lanAddressResolver(), !lanHost.isEmpty {
            let lanRoute = try TransportRoute.parse("lan://\(formatAddressForURI(lanHost)):\(port)")
            routes.append(lanRoute)
        }

        if let tailscaleRoute, !routes.contains(tailscaleRoute) {
            routes.append(tailscaleRoute)
        }
        if let cloudflareRoute = cloudflareState.activeRoute, !routes.contains(cloudflareRoute) {
            routes.append(cloudflareRoute)
        }
        return routes
    }

    func manualAddress(from routes: [TransportRoute], fallback: String?) -> String? {
        if let first = routes.first {
            switch first {
            case let .localNetwork(host, _):
                return host
            case let .tailnet(route):
                return route.magicDNSName
            case let .cloudflareNamedTunnel(hostname), let .cloudflareQuickTunnel(hostname):
                return hostname
            }
        }
        guard let fallback, !fallback.isEmpty else {
            return nil
        }
        return fallback
    }

    private func formatAddressForURI(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":"), !trimmed.hasPrefix("[") {
            return "[\(trimmed)]"
        }
        return trimmed
    }
}
