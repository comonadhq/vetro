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

    func approvePairing(_ approval: PendingPairingApproval, by hand: DesktopHand) -> Bool {
        guard hand.source != .program else {
            return false
        }
        switch approval {
        case let .manualCode(prompt): approveManualSAS(attemptID: prompt.attemptID)
        case let .quickTunnel(prompt): approveQuickTunnelPairing(attemptID: prompt.attemptID)
        }
        return true
    }

    func denyPairing(_ approval: PendingPairingApproval) {
        switch approval {
        case let .manualCode(prompt): denyManualSAS(attemptID: prompt.attemptID)
        case let .quickTunnel(prompt): denyQuickTunnelPairing(attemptID: prompt.attemptID)
        }
    }
}

struct PairingApprovalRow: View {
    let approval: PendingPairingApproval
    let controller: HostSessionController
    @State private var refusedID: String?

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
        let isRefused = refusedID == approval.id
        return KitRow(
            glyph: glyph,
            title: title,
            subtitle: isRefused ? "\(subtitle) \(DesktopHand.refusal)" : subtitle
        ) {
            HStack(spacing: 8) {
                Button(refuse) {
                    controller.denyPairing(approval)
                }
                .buttonStyle(.kit())
                Button(accept) {
                    refusedID = controller.approvePairing(approval, by: DesktopHand()) ? nil : approval.id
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
