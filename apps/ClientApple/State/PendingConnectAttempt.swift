import Foundation
import NetworkAdapters

struct PendingConnectAttempt: Equatable, Sendable {
    let token: UUID
    let hostPublicKeyHex: String
    let hostName: String
    let macSeenAtUnixSeconds: Int64?
    var hasPlan = false
}

extension WorkspaceStore {
    func startAttempt(to record: PairedHostRecord, token: UUID) {
        operationState = .connecting
        activeConnectToken = token
        useUpStart()
        payment.macAfterPlan = nil
        pendingConnectAttempt = PendingConnectAttempt(
            token: token,
            hostPublicKeyHex: record.publicKeyHex,
            hostName: record.hostName,
            macSeenAtUnixSeconds: firstScreen.facts[record.publicKeyHex]?.atUnixSeconds
        )
        firstScreen.chosenMac = record.publicKeyHex
    }
}
