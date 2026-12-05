import Foundation
import NetworkAdapters
import TransportCore

enum TailscalePeerPolicyMode: String, CaseIterable, Equatable, Sendable {
    case anyPeer = "Any Tailnet Peer"
    case allowedLogins = "Allowed Logins"
    case allowedTags = "Allowed Tags"
}

struct TailnetAdvert: Equatable, Sendable {
    let route: TransportRoute
    let stableNodeID: TailnetStableNodeID
    let signerLoginName: String
}

extension HostSessionController {
    var tailnetAdvert: TailnetAdvert? {
        guard let tailscaleRoute, let tailscaleStableNodeID, let tailscaleSignerLoginName else {
            return nil
        }
        return TailnetAdvert(
            route: tailscaleRoute,
            stableNodeID: tailscaleStableNodeID,
            signerLoginName: tailscaleSignerLoginName
        )
    }

    func refreshTailscaleRoute(expectedEpoch: UInt64? = nil) async {
        let epoch = expectedEpoch ?? hostingEpoch
        guard isHosting, listeningPort != nil, hostingEpoch == epoch else {
            return
        }
        guard hostTailnet != nil else {
            clearTailnetAdvert(summary: "Unavailable")
            return
        }
        let status = await refreshTailnetStatus()
        guard isHosting, hostingEpoch == epoch else {
            return
        }
        applyTailnetAdvert(status?.runningNode)
    }

    func applyTailnetAdvert(_ node: TailnetSelf?) {
        guard let node else {
            clearTailnetAdvert(summary: remoteSetup.step.line)
            return
        }
        guard let domain = try? TailnetDomain(validating: node.account.magicDNSSuffix) else {
            clearTailnetAdvert(summary: "No tailnet name")
            return
        }
        let route = TransportRoute.tailnet(TailnetRoute(node: node.nodeName, domain: domain))
        let advert = TailnetAdvert(
            route: route,
            stableNodeID: node.stableNodeID,
            signerLoginName: node.account.loginName
        )
        setTailnetAdvert(advert, summary: route.canonicalString)
    }

    func clearTailnetAdvert(summary: String) {
        setTailnetAdvert(nil, summary: summary)
    }

    private func setTailnetAdvert(_ advert: TailnetAdvert?, summary: String) {
        let isChanged = advert != tailnetAdvert
        tailscaleRoute = advert?.route
        tailscaleStableNodeID = advert?.stableNodeID
        tailscaleSignerLoginName = advert?.signerLoginName
        tailscaleStatusSummary = summary
        if isChanged {
            Task { await renewStaleQRCodeOffer() }
        }
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy?) async {
        tailscalePeerPolicy = policy
        syncTailscalePolicyDraft(from: policy)
        await sessionArbiter?.setTailscalePeerPolicy(policy)
    }

    func setAllowsOtherTailnetPeers(_ allows: Bool) async {
        guard allows else {
            await setTailscalePeerPolicy(nil)
            return
        }
        allowsOtherTailnetPeers = true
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

    func syncTailscalePolicyDraft(from policy: TailscalePeerPolicy?) {
        guard let policy else {
            allowsOtherTailnetPeers = false
            tailscalePolicyMode = .allowedLogins
            tailscalePolicyFilterText = ""
            return
        }
        allowsOtherTailnetPeers = true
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
