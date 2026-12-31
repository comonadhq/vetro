import SwiftUI

private let palette = KitPalette.standard

struct DesktopApproveButton: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?
    let action: @MainActor (HostSessionController) async -> Void
    @State private var fill: CGFloat
    @Environment(\.vetroOptics) private var optics

    init(
        mac: HostSessionController,
        desktop: DesktopAsk,
        work: Binding<Task<Void, Never>?>,
        action: @escaping @MainActor (HostSessionController) async -> Void
    ) {
        self.mac = mac
        self.desktop = desktop
        _work = work
        self.action = action
        _fill = State(initialValue: desktop.talk.isRested() ? 1 : 0)
    }

    private var key: DesktopApprovalKey? {
        guard !mac.ask.services.link.isPending else { return nil }
        return DesktopApprovalKey(
            isBarKey: mac.ask.services.panel.bar.isKey && !desktop.isEditingText,
            everywhere: mac.ask.services.shortcut.approvalKey
        )
    }

    var body: some View {
        Button {
            let (hand, card) = (DesktopHand(), desktop.talk.changedAt)
            work = Task { await desktop.approveByHand(hand, shown: card, on: mac, action) }
        } label: {
            HStack(spacing: 8) {
                Text("Do It")
                if let key { Text(verbatim: key.title).fontWeight(.regular).accessibilityHidden(true) }
            }
        }
        .buttonStyle(DesktopApproveStyle(fill: fill))
        .accessibilityHint(key?.spoken ?? "")
        .accessibilityIdentifier("desktopAsk.approve")
        .task(id: desktop.talk.changedAt) {
            let left = DesktopTalk.rest - desktop.talk.changedAt.duration(to: .now)
            guard left > .zero else { return fill = 1 }
            fill = 0
            if optics.motion == .full {
                withAnimation(.linear(duration: left / .seconds(1))) { fill = 1 }
            } else if await (try? Task.sleep(for: left)) != nil {
                fill = 1
            }
        }
    }
}

enum DesktopApprovalKey {
    case here, everywhere

    init?(isBarKey: Bool, everywhere key: DesktopShortcut.Key) {
        if isBarKey {
            self = .here
        } else if key == .enter {
            self = .everywhere
        } else {
            return nil
        }
    }

    var title: String {
        switch self {
        case .here: "↩"
        case .everywhere: DesktopShortcut.Key.enter.title
        }
    }

    var spoken: String {
        switch self {
        case .here: "Or press Return"
        case .everywhere: "Or press Control Shift Return"
        }
    }
}

struct DesktopApproveStyle: ButtonStyle {
    let fill: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        label
            .foregroundStyle(palette.textConsent.color)
            .background(palette.badge.color, in: .capsule)
            .overlay {
                label
                    .foregroundStyle(.white)
                    .background(KitButtonFill.consent.color(pressed: configuration.isPressed), in: .capsule)
                    .mask(alignment: .leading) { Rectangle().scaleEffect(x: fill, anchor: .leading) }
                    .accessibilityHidden(true)
            }
            .contentShape(.capsule)
            .fixedSize()
    }
}
