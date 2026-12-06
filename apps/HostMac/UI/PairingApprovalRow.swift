import SwiftUI

enum PendingPairingApproval: Equatable, Identifiable {
    case manualCode(PendingManualCodePrompt)
    case quickTunnel(PendingQuickTunnelApprovalPrompt)

    var id: String {
        switch self {
        case let .manualCode(prompt): "manual-code-\(prompt.attemptID.uuidString)"
        case let .quickTunnel(prompt): prompt.attemptID.uuidString
        }
    }
}

extension HostSessionController {
    var pendingPairingApprovals: [PendingPairingApproval] {
        [
            activePairingOffer?.pendingManualCode.map(PendingPairingApproval.manualCode),
            cloudflareState.pendingQuickTunnelApproval.map(PendingPairingApproval.quickTunnel)
        ].compactMap(\.self)
    }

    func resolve(_ approval: PendingPairingApproval, approved: Bool) {
        switch (approval, approved) {
        case let (.manualCode(prompt), true): approveManualSAS(attemptID: prompt.attemptID)
        case let (.manualCode(prompt), false): denyManualSAS(attemptID: prompt.attemptID)
        case let (.quickTunnel(prompt), true): approveQuickTunnelPairing(attemptID: prompt.attemptID)
        case let (.quickTunnel(prompt), false): denyQuickTunnelPairing(attemptID: prompt.attemptID)
        }
    }
}

struct PairingApprovalRow: View {
    let approval: PendingPairingApproval
    let controller: HostSessionController

    var body: some View {
        switch approval {
        case let .manualCode(prompt):
            row(
                glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
                title: "Match code \(prompt.code)?",
                subtitle: "Approve only if your iPhone or iPad shows this code.",
                isSubtitleMonospaced: false
            )
        case let .quickTunnel(prompt):
            row(
                glyph: KitRowGlyph(systemImage: "exclamationmark.shield", tint: .orange),
                title: "Approve Quick Tunnel pairing for \(prompt.clientName)?",
                subtitle: "Session Code: \(prompt.shortAuthenticationString)",
                isSubtitleMonospaced: true
            )
        }
    }

    private func row(glyph: KitRowGlyph, title: String, subtitle: String, isSubtitleMonospaced: Bool) -> some View {
        KitRow(glyph: glyph, title: title, subtitle: subtitle, isSubtitleMonospaced: isSubtitleMonospaced) {
            HStack(spacing: 8) {
                Button("Deny") {
                    controller.resolve(approval, approved: false)
                }
                .buttonStyle(.kit())
                Button("Approve") {
                    controller.resolve(approval, approved: true)
                }
                .buttonStyle(.kit(.prominent))
            }
        }
    }
}

struct PairingApprovalCard: View {
    let approvals: [PendingPairingApproval]
    let controller: HostSessionController

    var body: some View {
        if !approvals.isEmpty {
            KitCard {
                ForEach(approvals) { approval in
                    PairingApprovalRow(approval: approval, controller: controller)
                }
            }
        }
    }
}
