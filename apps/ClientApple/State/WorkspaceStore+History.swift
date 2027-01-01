import CoreProtocol
import Foundation

extension WorkspaceStore {
    var macNames: [String: String] {
        Dictionary(pairedHosts.map { ($0.publicKeyHex, $0.hostName) }, uniquingKeysWith: { first, _ in first })
    }

    var openQuestions: Set<UUID> {
        guard connectionState.isConnected else { return [] }
        return approvals.inbox.openIDs.union([screenState.handoff.id, jobs.board.dialog?.id].compactMap(\.self))
    }

    func mac(of row: HistoryRow) -> PairedHostRecord? {
        pairedHosts.first { $0.publicKeyHex == row.peer }
    }

    func openHistory(_ row: HistoryRow) {
        guard let mac = mac(of: row) else { return }
        guard row.state == .waiting else {
            showMac(mac)
            return
        }
        Task {
            let endsAt = row.endsAt.flatMap { UInt64(exactly: $0.timeIntervalSince1970.rounded(.up)) }
            if row.event == .alert, let id = row.reference, let endsAt {
                await openAlert(
                    ApprovalAlert(id: id, endsAtUnixSeconds: endsAt),
                    mac: mac,
                    atUnixSeconds: UInt64(Date.now.timeIntervalSince1970),
                    action: .open
                )
            } else {
                let host = WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex)
                await handleIncomingSurfaceTarget(.host(host), source: .alert)
            }
        }
    }
}
