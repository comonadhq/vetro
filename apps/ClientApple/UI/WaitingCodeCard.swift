import SwiftUI
import TransportCore

struct WaitingCodeCard: View {
    let store: WorkspaceStore
    let pending: PendingTailnetPairing
    let reach: TailnetReach

    var body: some View {
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            if let card = TailnetJoinCard(
                reach: reach,
                hostName: pending.hostName,
                isStalled: isStalled,
                isPairing: pending.reason == .unreached
            ) {
                TailnetActionScope(store: store, retryHost: nil, onRetry: onRetry) { perform in
                    TailnetJoinCardContent(card: card, onAction: perform)
                }
            }
        }
        .accessibilityIdentifier("pairing.waiting")
    }
}
