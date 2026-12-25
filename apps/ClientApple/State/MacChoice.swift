import Foundation
import TransportCore

struct MacChoice: Equatable, Identifiable, Sendable {
    struct Facts: Equatable, Sendable {
        var isOfSession = false
        var sessionRoute: TransportRoute?
        var isNearby = false
        var reach: TailnetReach
        var isStalled = false
        var hasAnswered = false
        var known = MacState.checking
        var refusesThisDevice = false
    }

    let host: PairedHostRecord
    let facts: Facts
    let detail: LocalizedStringResource
    let state: LocalizedStringResource
    var isPresent = false
    var canSwitch = false
    var name: String

    var id: String {
        host.publicKeyHex
    }

    init(host: PairedHostRecord, facts: Facts) {
        self.host = host
        self.facts = facts
        name = host.hostName
        if facts.isOfSession {
            detail = facts.sessionRoute?.word ?? "Connected"
            state = "Connected"
            isPresent = true
        } else if facts.refusesThisDevice {
            detail = "\(host.hostName) refused the connection."
            state = "Refused"
        } else if facts.isNearby {
            detail = "Local Network"
            state = "Ready"
            canSwitch = true
        } else if facts.reach == .ready || facts.reach == .connected {
            detail = "Tailscale"
            state = "Ready"
            canSwitch = true
        } else if case .known(.asleep, _) = facts.known {
            detail = "\(host.hostName) went to sleep."
            state = facts.known.line
        } else if facts.known == .missed(.needsSignIn) {
            detail = facts.known.line
            state = "Sign in"
        } else if let saved = host.parsedRoutes.first(where: \.isCloudflare) {
            detail = saved.word
            state = "Saved"
            canSwitch = true
        } else if facts.hasAnswered, let saved = host.parsedRoutes.first(where: \.isLocalNetwork) {
            detail = saved.word
            state = "Awake"
            canSwitch = true
        } else if facts.reach != .lanOnly {
            let summary = TailnetReachSummary(
                reach: facts.reach,
                hostName: host.hostName,
                isStalled: facts.isStalled
            )
            detail = summary.line
            state = facts.isStalled ? "No Answer" : summary.word
        } else {
            detail = "\(host.hostName) does not answer on this network."
            state = "No Answer"
        }
    }

    var afterStall: Self {
        var stalled = facts
        stalled.isStalled = facts.reach == .findingRoute || facts.reach == .contactingTailscale
        var choice = Self(host: host, facts: stalled)
        choice.name = name
        return choice
    }
}

extension PairedHostRecord {
    func name(among macs: [Self]) -> String {
        let hasTwin = macs.contains { $0.hostName == hostName && $0.publicKeyHex != publicKeyHex }
        guard hasTwin, let address = (tailscaleRoute ?? parsedRoutes.first)?.shownAddress else {
            return hostName
        }
        return "\(hostName) (\(address))"
    }
}

struct MacChoiceGroup: Equatable, Identifiable, Sendable {
    let id: String
    let name: String?
    let choices: [MacChoice]

    static func grouped(_ choices: [MacChoice], by groups: [DeviceGroup]) -> [Self] {
        let known = Set(groups.map(\.id))
        let named = groups
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { group in
                Self(id: group.id, name: group.name, choices: choices.filter { $0.host.groupID == group.id })
            }
        let rest = Self(
            id: "",
            name: nil,
            choices: choices.filter { choice in choice.host.groupID.map { !known.contains($0) } ?? true }
        )
        return (named + [rest]).filter { !$0.choices.isEmpty }
    }
}

private extension TransportRoute {
    var word: LocalizedStringResource {
        switch self {
        case .localNetwork: "Local Network"
        case .tailnet: "Tailscale"
        case .cloudflareNamedTunnel: "Cloudflare Tunnel"
        case .cloudflareQuickTunnel: "Quick Tunnel"
        }
    }

    var isCloudflare: Bool {
        switch self {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: true
        case .localNetwork, .tailnet: false
        }
    }
}

extension MacState {
    var isAwake: Bool {
        switch self {
        case .known(.awake, _), .known(.locked, _): true
        case .known(.asleep, _), .checking, .missed: false
        }
    }
}
