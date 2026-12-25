import Foundation
import TransportCore

extension WorkspaceStore {
    private static let macChoiceRefresh: Duration = .seconds(5)

    var macOfSession: PairedHostRecord? {
        guard connectionState.isConnected else {
            return nil
        }
        return pairedHosts.first { $0.publicKeyHex == activeConnectedHostPublicKeyHex }
    }

    var macChoices: [MacChoice] {
        guard pairedHosts.count > 1 else {
            return []
        }
        let present = macOfSession?.publicKeyHex
        let nearby = preferRemoteOverLocalNetwork ? [] : Set(discoveredHosts.map(\.hostPublicKeyFingerprint))
        return pairedHosts.map { host in
            var choice = MacChoice(host: host, facts: MacChoice.Facts(
                isOfSession: host.publicKeyHex == present,
                sessionRoute: activeTransportRoute,
                isNearby: nearby.contains(String(host.publicKeyHex.prefix(16))),
                reach: tailnetReach(for: host),
                hasAnswered: !preferRemoteOverLocalNetwork && answeredHere(host),
                known: macState(of: host),
                refusesThisDevice: firstScreen.refusals.contains(host.publicKeyHex)
            ))
            choice.name = host.name(among: pairedHosts)
            return choice
        }
    }

    private func answeredHere(_ host: PairedHostRecord) -> Bool {
        guard let answer = firstScreen.localAnswers[host.publicKeyHex] else {
            return false
        }
        return macState(of: host).isAwake
            && MacFact(condition: .awake, atUnixSeconds: answer).isFresh(at: firstScreen.now)
    }

    var macChoiceGroups: [MacChoiceGroup] {
        MacChoiceGroup.grouped(macChoices, by: deviceGroups)
    }

    var returnMac: PairedHostRecord? {
        guard let mac = productivity.returnMac, pendingConnectAttempt?.hostPublicKeyHex != mac.publicKeyHex else {
            return nil
        }
        return mac
    }

    func switchMac(to host: PairedHostRecord) async {
        try? await connect(to: host, replacePendingConnect: true)
    }

    func returnToMac() async {
        if let mac = returnMac {
            await switchMac(to: mac)
        }
    }

    func noteReturnMac() {
        productivity.returnMac = macOfSession ?? productivity.returnMac
    }

    func forgetFailedRouteTests() {
        for host in pairedHosts where tailnetRouteTests[host.publicKeyHex] != .passed || isKnownAsleep(host) {
            tailnetRouteTests[host.publicKeyHex] = nil
        }
    }

    func keepMacChoicesFresh() async {
        guard !macChoices.isEmpty else {
            return
        }
        forgetFailedRouteTests()
        while !Task.isCancelled {
            firstScreen.now = clock()
            if case .running = tailnetNodeState {
                await receiveTailnetState(tailnetNodeState)
            }
            try? await Task.sleep(for: Self.macChoiceRefresh)
        }
    }

    func connectStoppedMessage(_ hostName: String) -> LocalizedStringResource {
        "The connection to \(hostName) stopped because Vetro was not in front. Tap the Mac to try again."
    }

    func connectNotSavedMessage(_ hostName: String) -> LocalizedStringResource {
        "This device could not save the connection to \(hostName). Unlock it, then try again."
    }

    var isActiveMacAsleep: Bool {
        productivity.suppressAutoFailoverForSleepToken == activeSessionToken
            && activeConnectedHostPublicKeyHex.flatMap { firstScreen.facts[$0]?.condition } == .asleep
    }
}
