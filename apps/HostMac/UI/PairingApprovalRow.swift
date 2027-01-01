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
                title: "Does your phone show \(prompt.code)?",
                subtitle: "Pair it only if both numbers are the same.",
                refuse: "No",
                accept: "Yes, Pair It"
            )
        case let .quickTunnel(prompt):
            row(
                glyph: KitRowGlyph(systemImage: "exclamationmark.shield", tint: .caution),
                title: "Pair \(prompt.clientName) through Quick Tunnel?",
                subtitle: "Approve only if your device shows \(prompt.shortAuthenticationString)."
            )
        }
    }

    private func row(
        glyph: KitRowGlyph,
        title: String,
        subtitle: String,
        refuse: String = "Deny",
        accept: String = "Approve"
    ) -> some View {
        KitRow(glyph: glyph, title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                Button(refuse) {
                    controller.resolve(approval, approved: false)
                }
                .buttonStyle(.kit())
                Button(accept) {
                    controller.resolve(approval, approved: true)
                }
                .buttonStyle(.kit(.consent))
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
