import SwiftUI

struct DesktopApproveButton: View {
    let title: String
    let mac: HostSessionController
    let desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?
    let action: @MainActor (HostSessionController) async -> Void
    @State private var isResting = true

    var body: some View {
        HStack(spacing: 8) {
            Button(title) {
                let hand = DesktopHand()
                work = Task { await desktop.approveByHand(hand, on: mac, action) }
            }
            .buttonStyle(.kit(.consent))
            if mac.ask.services.shortcut.approvalKey != .off {
                Text(verbatim: mac.ask.services.shortcut.approvalKey.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(KitPalette.standard.textSecondary.color)
                    .opacity(isResting ? 0 : 1)
                    .accessibilityLabel("Or press Control Shift Return")
            }
        }
        .task(id: desktop.talk.changedAt) {
            isResting = !desktop.talk.isRested()
            guard isResting else { return }
            let left = DesktopTalk.rest - desktop.talk.changedAt.duration(to: .now)
            guard await (try? Task.sleep(for: max(left, .zero))) != nil else { return }
            isResting = false
        }
    }
}
