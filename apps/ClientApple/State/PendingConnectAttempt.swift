import Foundation
import NetworkAdapters
import TransportCore

struct PendingConnectAttempt: Equatable, Sendable {
    let token: UUID
    let hostPublicKeyHex: String
    let hostName: String
    let macSeenAtUnixSeconds: Int64?
    var way: MacWay
    var hasPlan = false
    var staysInList = false
    var chosenRoute: TransportRoute?
}

extension PairedHostRecord {
    func wayToDial(chosen: TransportRoute?, answered: TransportRoute?, isRemoteFirst: Bool) -> MacWay {
        let remote = parsedRoutes.filter { !$0.isLocalNetwork }
        let dialed = isRemoteFirst && !remote.isEmpty ? remote : parsedRoutes
        let route = chosen ?? answered.flatMap { dialed.contains($0) ? $0 : nil } ?? dialed.first
        return route.map(MacWay.init) ?? .wifi
    }
}

extension WorkspaceStore {
    func startAttempt(to record: PairedHostRecord, preferredRoute: TransportRoute?, token: UUID) {
        endSample()
        #if VETRO_WORD_LINE
            lentMicrophone.stop()
        #endif
        operationState = .connecting
        activeConnectToken = token
        useUpStart()
        payment.macAfterPlan = nil
        pendingConnectAttempt = PendingConnectAttempt(
            token: token,
            hostPublicKeyHex: record.publicKeyHex,
            hostName: record.hostName,
            macSeenAtUnixSeconds: firstScreen.facts[record.publicKeyHex]?.atUnixSeconds,
            way: record.wayToDial(
                chosen: preferredRoute,
                answered: lobbyRoute(for: record),
                isRemoteFirst: preferRemoteOverLocalNetwork
            ),
            staysInList: !connectionState.isConnected && macState(of: record).isUnlikelyToAnswer,
            chosenRoute: preferredRoute
        )
        firstScreen.chosenMac = record.publicKeyHex
    }

    func noteDial(over route: TransportRoute, token: UUID) {
        if pendingConnectAttempt?.token == token {
            pendingConnectAttempt?.way = MacWay(route)
        }
    }
}
