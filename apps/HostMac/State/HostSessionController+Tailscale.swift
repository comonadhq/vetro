import Foundation
import NetworkAdapters
import TransportCore

enum TailscalePeerPolicyMode: String, CaseIterable, Equatable, Sendable {
    case anyPeer = "Any Tailnet Peer"
    case allowedLogins = "Allowed Logins"
    case allowedTags = "Allowed Tags"
}

struct TailscalePolicyEditorState: Equatable, Sendable {
    var allowsOtherPeers: Bool
    var mode: TailscalePeerPolicyMode
    var filterText: String
    var activePolicy: TailscalePeerPolicy?

    static func parseFilterEntries(_ filterText: String) -> Set<String> {
        Set(
            filterText
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }
}

enum TailscalePolicyEditorAction: Equatable, Sendable {
    case setAllowsOtherPeers(Bool)
    case selectMode(TailscalePeerPolicyMode)
    case applyDraft(mode: TailscalePeerPolicyMode, filterText: String)
    case syncFromPolicy(TailscalePeerPolicy?)
}

struct TailscalePolicyTransition: Equatable, Sendable {
    let state: TailscalePolicyEditorState
    let action: TailscalePolicyEditorAction
}

func reduceTailscalePolicyEditor(_ input: TailscalePolicyTransition) -> TailscalePolicyEditorState {
    switch input.action {
    case let .setAllowsOtherPeers(allows):
        guard allows else {
            return TailscalePolicyEditorState(
                allowsOtherPeers: false,
                mode: .allowedLogins,
                filterText: "",
                activePolicy: nil
            )
        }
        guard !input.state.allowsOtherPeers else {
            return input.state
        }
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedLogins,
            filterText: "",
            activePolicy: nil
        )
    case let .selectMode(nextMode):
        return reduceTailscalePolicyModeSelection(state: input.state, nextMode: nextMode)
    case let .applyDraft(mode, filterText):
        return reduceTailscalePolicyApplyDraft(state: input.state, mode: mode, filterText: filterText)
    case let .syncFromPolicy(policy):
        return tailscalePolicyEditorState(for: policy)
    }
}

private func reduceTailscalePolicyModeSelection(
    state: TailscalePolicyEditorState,
    nextMode: TailscalePeerPolicyMode
) -> TailscalePolicyEditorState {
    switch nextMode {
    case .anyPeer:
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .anyPeer,
            filterText: "",
            activePolicy: .anyOnlineTailnetPeer
        )
    case .allowedLogins:
        if case .allowedLogins = state.activePolicy {
            return TailscalePolicyEditorState(
                allowsOtherPeers: true,
                mode: .allowedLogins,
                filterText: state.filterText,
                activePolicy: state.activePolicy
            )
        }
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedLogins,
            filterText: state.mode == .allowedLogins ? state.filterText : "",
            activePolicy: nil
        )
    case .allowedTags:
        if case .allowedTags = state.activePolicy {
            return TailscalePolicyEditorState(
                allowsOtherPeers: true,
                mode: .allowedTags,
                filterText: state.filterText,
                activePolicy: state.activePolicy
            )
        }
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedTags,
            filterText: state.mode == .allowedTags ? state.filterText : "",
            activePolicy: nil
        )
    }
}

private func reduceTailscalePolicyApplyDraft(
    state: TailscalePolicyEditorState,
    mode: TailscalePeerPolicyMode,
    filterText: String
) -> TailscalePolicyEditorState {
    let entries = TailscalePolicyEditorState.parseFilterEntries(filterText)
    switch mode {
    case .anyPeer:
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .anyPeer,
            filterText: "",
            activePolicy: .anyOnlineTailnetPeer
        )
    case .allowedLogins:
        guard !entries.isEmpty else {
            return state
        }
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedLogins,
            filterText: entries.sorted().joined(separator: ", "),
            activePolicy: .allowedLogins(entries)
        )
    case .allowedTags:
        guard !entries.isEmpty else {
            return state
        }
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedTags,
            filterText: entries.sorted().joined(separator: ", "),
            activePolicy: .allowedTags(entries)
        )
    }
}

private func tailscalePolicyEditorState(for policy: TailscalePeerPolicy?) -> TailscalePolicyEditorState {
    guard let policy else {
        return TailscalePolicyEditorState(
            allowsOtherPeers: false,
            mode: .allowedLogins,
            filterText: "",
            activePolicy: nil
        )
    }
    switch policy {
    case .anyOnlineTailnetPeer:
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .anyPeer,
            filterText: "",
            activePolicy: .anyOnlineTailnetPeer
        )
    case let .allowedLogins(logins):
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedLogins,
            filterText: logins.sorted().joined(separator: ", "),
            activePolicy: .allowedLogins(logins)
        )
    case let .allowedTags(tags):
        return TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedTags,
            filterText: tags.sorted().joined(separator: ", "),
            activePolicy: .allowedTags(tags)
        )
    }
}

func tailscalePolicyStatusSummary(_ state: TailscalePolicyEditorState) -> String {
    guard let policy = state.activePolicy else {
        switch state.mode {
        case .allowedLogins:
            return "Active: Your account only. Enter logins and click Apply to allow others."
        case .allowedTags:
            return "Active: Your account only. Enter tags and click Apply to allow others."
        case .anyPeer:
            return "Active: Your account only."
        }
    }
    let draftEntries = TailscalePolicyEditorState.parseFilterEntries(state.filterText)
    switch policy {
    case .anyOnlineTailnetPeer:
        return "Active: Any online device on your tailnet."
    case let .allowedLogins(logins):
        let list = logins.sorted().joined(separator: ", ")
        if state.mode == .allowedLogins, draftEntries == logins {
            return "Active: Allowed logins (\(list))."
        }
        return "Active: Allowed logins (\(list)). Click Apply to save changes."
    case let .allowedTags(tags):
        let list = tags.sorted().joined(separator: ", ")
        if state.mode == .allowedTags, draftEntries == tags {
            return "Active: Allowed tags (\(list))."
        }
        return "Active: Allowed tags (\(list)). Click Apply to save changes."
    }
}

struct TailnetAdvert: Equatable, Sendable {
    let route: TransportRoute
    let stableNodeID: TailnetStableNodeID
    let signerLoginName: String
}

extension HostSessionController {
    var tailscalePolicyEditorState: TailscalePolicyEditorState {
        TailscalePolicyEditorState(
            allowsOtherPeers: allowsOtherTailnetPeers,
            mode: tailscalePolicyMode,
            filterText: tailscalePolicyFilterText,
            activePolicy: tailscalePeerPolicy
        )
    }

    var tailscalePolicyStatusLine: String {
        tailscalePolicyStatusSummary(tailscalePolicyEditorState)
    }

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
            clearTailnetAdvert(summary: remoteSetupStep.line)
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
        applyTailscalePolicyEditorState(
            reduceTailscalePolicyEditor(
                TailscalePolicyTransition(state: tailscalePolicyEditorState, action: .syncFromPolicy(policy))
            )
        )
        await syncTailscalePolicyToArbiter()
    }

    func setAllowsOtherTailnetPeers(_ allows: Bool) async {
        let previousPolicy = tailscalePeerPolicy
        applyTailscalePolicyEditorState(
            reduceTailscalePolicyEditor(
                TailscalePolicyTransition(state: tailscalePolicyEditorState, action: .setAllowsOtherPeers(allows))
            )
        )
        if !allows || tailscalePeerPolicy != previousPolicy {
            await syncTailscalePolicyToArbiter()
        }
    }

    func selectTailscalePolicyMode(_ nextMode: TailscalePeerPolicyMode) async {
        let previousPolicy = tailscalePeerPolicy
        applyTailscalePolicyEditorState(
            reduceTailscalePolicyEditor(
                TailscalePolicyTransition(state: tailscalePolicyEditorState, action: .selectMode(nextMode))
            )
        )
        if nextMode == .anyPeer || tailscalePeerPolicy != previousPolicy {
            await syncTailscalePolicyToArbiter()
        }
    }

    static func parseTailscalePolicyFilterEntries(_ filterText: String) -> Set<String> {
        TailscalePolicyEditorState.parseFilterEntries(filterText)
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
        let previousState = tailscalePolicyEditorState
        let nextState = reduceTailscalePolicyEditor(
            TailscalePolicyTransition(state: previousState, action: .applyDraft(mode: mode, filterText: filterText))
        )
        let shouldSync = mode == .anyPeer || !Self.parseTailscalePolicyFilterEntries(filterText).isEmpty
        applyTailscalePolicyEditorState(nextState)
        if shouldSync {
            await syncTailscalePolicyToArbiter()
        }
    }

    func syncTailscalePolicyDraft(from policy: TailscalePeerPolicy?) {
        applyTailscalePolicyEditorState(
            reduceTailscalePolicyEditor(
                TailscalePolicyTransition(state: tailscalePolicyEditorState, action: .syncFromPolicy(policy))
            )
        )
    }

    private func applyTailscalePolicyEditorState(_ next: TailscalePolicyEditorState) {
        allowsOtherTailnetPeers = next.allowsOtherPeers
        tailscalePolicyMode = next.mode
        tailscalePolicyFilterText = next.filterText
        tailscalePeerPolicy = next.activePolicy
    }

    private func syncTailscalePolicyToArbiter() async {
        let previous = tailscalePolicySyncTask
        let task = Task { @MainActor in
            await previous?.value
            await sessionArbiter?.setTailscalePeerPolicy(tailscalePeerPolicy)
        }
        tailscalePolicySyncTask = task
        await task.value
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
