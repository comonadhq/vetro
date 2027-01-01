import SwiftUI

struct FirstScreenNotices: View {
    let store: WorkspaceStore
    var mac: PairedHostRecord?
    var macsInList: [PairedHostRecord]?
    var showsReconnection = true

    var body: some View {
        let notices = macsInList.map { store.noticesAboveTheList(of: $0) } ?? store.notices(onPageOf: mac)
        ForEach(notices, id: \.self) { notice in
            if notice != .reconnection || showsReconnection { card(of: notice) }
        }
    }

    @ViewBuilder
    private func card(of notice: FirstScreenNotice) -> some View {
        switch notice {
        case .waking:
            if let attempt = store.pendingWakeAttempt {
                waitingCard("Waking \(attempt.hostName)...") { store.cancelPendingWake() }
            }
        case .connecting:
            if let attempt = store.pendingConnectAttempt {
                waitingCard("Connecting to \(attempt.hostName)...") {
                    Task { await store.cancelPendingConnect(token: attempt.token) }
                }
            }
        case .reconnection:
            ReconnectionCardView(store: store)
        case .ended:
            if let ended = store.endedSession {
                let isBesideConnect = mac != nil && mac?.publicKeyHex == ended.hostPublicKeyHex
                SessionEndCardView(store: store, ended: ended, isBesideConnect: isBesideConnect)
            }
        case .planWait, .localNetworkOff, .problem, .unfinishedFile, .returnToMac:
            deviceCard(of: notice)
        }
    }

    @ViewBuilder
    private func deviceCard(of notice: FirstScreenNotice) -> some View {
        switch notice {
        case .planWait:
            PlanWaitCard(store: store)
        case .localNetworkOff:
            LocalNetworkOffCard()
        case .problem:
            problemCard
        case .unfinishedFile:
            unfinishedFileCard
        case .returnToMac:
            if let mac = store.returnMac {
                KitCard {
                    KitActionRow(title: "Back to \(mac.hostName)") {
                        Task { await store.returnToMac() }
                    }
                }
            }
        case .waking, .connecting, .reconnection, .ended:
            EmptyView()
        }
    }

    @ViewBuilder
    private var problemCard: some View {
        if let errorMessage = store.lastErrorMessage {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: errorMessage
                ) {
                    CardCloseButton.space
                }
                .overlay(alignment: .topTrailing) {
                    CardCloseButton(action: store.dismissProblem)
                        .accessibilityIdentifier("lobby.problem.close")
                }
            }
        }
    }

    @ViewBuilder
    private var unfinishedFileCard: some View {
        if let text = store.unfinishedFileText {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: store.fileTransferProgress.symbolName, tint: .blue),
                    title: text
                )
                KitActionRow(title: "Dismiss", action: store.dismissFileTransferProgress)
            }
        }
    }

    private func waitingCard(_ title: LocalizedStringResource, onCancel: @escaping () -> Void) -> some View {
        KitCard {
            KitRow(title: title) {
                ProgressView()
            }
            KitActionRow(title: "Cancel", role: .refusal, action: onCancel)
        }
    }
}
