import SwiftUI

private let palette = KitPalette.standard

struct DesktopReviewCard<Extra: View>: View {
    struct Step {
        let symbol: String
        let title: String
        var detail = ""
        var appPath: String?
    }

    let mac: HostSessionController
    let desktop: DesktopAsk
    let step: Step
    @Binding var work: Task<Void, Never>?
    var hovering: Binding<Bool> = .constant(false)
    let action: @MainActor (HostSessionController) async -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                picture
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: step.title)
                        .kitType(.question)
                        .foregroundStyle(palette.textPrimary.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("desktopAsk.step")
                    DesktopSaidLine(desktop: desktop)
                    if !step.detail.isEmpty {
                        Text(verbatim: step.detail).font(.callout).foregroundStyle(palette.textSecondary.color)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            extra
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    buttons
                    Spacer(minLength: 12)
                    escapeHint
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) { buttons }
                    escapeHint
                }
            }
            DesktopLaterSteps(desktop: desktop)
        }
    }

    @ViewBuilder private var buttons: some View {
        DesktopApproveButton(mac: mac, desktop: desktop, work: $work, action: action)
            .onHover { hovering.wrappedValue = $0 }
            .onDisappear { hovering.wrappedValue = false }
        if desktop.canChange, !mac.ask.services.link.isPending {
            Button("Change") { desktop.revise(on: mac) }
                .buttonStyle(.kit())
                .accessibilityIdentifier("desktopAsk.revise")
        }
    }

    private var escapeHint: some View {
        DesktopEscapeHint(keys: desktop.escapeKeys(
            isBarKey: mac.ask.services.panel.bar.isKey, isTool: mac.ask.services.link.isPending
        ))
    }

    @ViewBuilder private var picture: some View {
        if let path = step.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable().frame(width: 44, height: 44).accessibilityHidden(true)
        } else {
            Image(systemName: step.symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(palette.textAction.color)
                .frame(width: 44, height: 44)
                .background(palette.textAction.color.opacity(0.1), in: .rect(cornerRadius: KitRadius.inner))
                .accessibilityHidden(true)
        }
    }
}

extension DesktopReviewCard where Extra == EmptyView {
    init(
        mac: HostSessionController,
        desktop: DesktopAsk,
        step: Step,
        work: Binding<Task<Void, Never>?>,
        action: @escaping @MainActor (HostSessionController) async -> Void
    ) {
        self.init(mac: mac, desktop: desktop, step: step, work: work, action: action) { EmptyView() }
    }
}

struct DesktopSaidLine: View {
    let desktop: DesktopAsk

    var body: some View {
        if let request = desktop.shownRequest {
            Text(verbatim: request)
                .foregroundStyle(palette.textSecondary.color)
                .lineLimit(2)
                .accessibilityIdentifier("desktopAsk.said")
        }
    }
}

struct DesktopLaterSteps: View {
    let desktop: DesktopAsk

    var body: some View {
        if !desktop.remaining.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(desktop.remaining.enumerated()), id: \.offset) { offset, next in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        KitStepIndex(
                            place: KitStepPlace(
                                number: desktop.number + offset + 1,
                                count: desktop.number + desktop.remaining.count
                            ),
                            state: .next
                        )
                        Text(verbatim: "Then: " + desktop.title(of: next))
                            .foregroundStyle(palette.textSecondary.color)
                            .lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

enum DesktopEscapeKeys: Equatable {
    case stopsHere
    case pausesThenStops
    case endsStepThenStops
    case stopsAfterTwo

    var parts: [(presses: Int, effect: String)] {
        switch self {
        case .stopsHere: [(1, "stops everything")]
        case .pausesThenStops: [(1, "pauses"), (2, "stops everything")]
        case .endsStepThenStops: [(1, "ends this step"), (2, "stops everything")]
        case .stopsAfterTwo: [(2, "stops everything")]
        }
    }

    var spoken: String {
        switch self {
        case .stopsHere: "Escape stops everything."
        case .pausesThenStops: "Escape pauses this step. Escape two times stops everything."
        case .endsStepThenStops: "Escape ends this step. Escape two times stops everything."
        case .stopsAfterTwo: "Escape two times stops everything."
        }
    }
}

struct DesktopEscapeHint: View {
    let keys: DesktopEscapeKeys

    var body: some View {
        HStack(spacing: 10) {
            ForEach(keys.parts, id: \.presses) { part in
                HStack(spacing: 4) {
                    ForEach(0 ..< part.presses, id: \.self) { _ in
                        Text(verbatim: "esc")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .overlay(
                                RoundedRectangle(cornerRadius: KitRadius.small)
                                    .strokeBorder(palette.textSecondary.color.opacity(0.5))
                            )
                    }
                    Text(verbatim: part.effect).font(.callout)
                }
            }
        }
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.spoken)
        .accessibilityIdentifier("desktopAsk.escape")
    }
}
