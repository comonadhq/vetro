import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct WindowListSection: View {
    let store: WorkspaceStore

    var body: some View {
        if !store.hidesWindowNames, !isUnknown {
            KitSection(header: "All Windows") {
                if store.shownWindows.isEmpty {
                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 52)
                    } else {
                        KitRow(title: "The Mac shows no window now. Open one on the Mac.")
                    }
                } else {
                    ForEach(store.shownWindows) { window in
                        WindowRow(store: store, window: window)
                    }
                }
            }
            .modifier(LateDimming(isActive: isLoading && !store.shownWindows.isEmpty))
        }
    }

    private var isUnknown: Bool {
        store.isWindowArrangementKnownToMac && store.windows.board == nil && !isLoading
    }

    private var isLoading: Bool {
        store.windows.listID != nil || store.displayFocusState.isLoadingWindows
    }
}

private struct WindowRow: View {
    let store: WorkspaceStore
    let window: ShownWindow

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = kitRowLayout(for: dynamicTypeSize)
        Button {
            store.tapWindow(window)
        } label: {
            HStack(spacing: KitMetrics.tileGap) {
                MacAppTile(artwork: store.artwork(for: window.window), size: tileSize)
                layout {
                    WindowNameText(window: window)
                    WorkIndicator(isWorking: store.windows.arranging?.work == .row(window.id)) {
                        trailing
                    }
                }
            }
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .disabled(!store.isWindowTapPossible)
        .containerValue(\.kitDividerLeading, KitMetrics.rowInset + tileSize + KitMetrics.tileGap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
        .accessibilityAddTraits(isAlone ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("windows.row")
    }

    @ViewBuilder
    private var trailing: some View {
        if isAlone {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
        } else if comesHere {
            Text("Bring Here")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
        }
    }

    private var isAlone: Bool {
        store.focusedWindowInfo?.identity.windowID == window.id
    }

    private var comesHere: Bool {
        !window.isHere && store.canArrangeWindows
    }

    private var spokenLabel: String {
        comesHere ? "\(window.spokenName), \(String(localized: "Bring Here"))" : window.spokenName
    }
}

struct WindowNameText: View {
    let window: ShownWindow

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: window.title)
                .font(.body)
                .foregroundStyle(palette.textPrimary.color)
            if let app = window.app {
                Text(verbatim: app)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .multilineTextAlignment(.leading)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ShownWindow {
    var spokenName: String {
        [title, app].compactMap(\.self).joined(separator: ", ")
    }
}

private struct LateDimming: ViewModifier {
    let isActive: Bool

    @State private var isLate = false

    func body(content: Content) -> some View {
        content
            .opacity(isActive && isLate ? 0.5 : 1)
            .task(id: isActive) {
                isLate = false
                guard isActive else {
                    return
                }
                try? await Task.sleep(for: .milliseconds(300))
                isLate = !Task.isCancelled
            }
    }
}

struct WindowsNotice: Equatable {
    enum Action {
        case tryAgain
        case dismiss
    }

    let symbol: String
    let message: LocalizedStringResource
    var nextStep: LocalizedStringResource?
    var action: Action?

    static func problem(
        _ problem: ClientWindowsState.Problem,
        nextStep: (InputBlockReason) -> LocalizedStringResource
    ) -> Self {
        if case let .blocked(reason) = problem {
            var notice = block(reason, nextStep: nextStep)
            notice.action = .dismiss
            return notice
        }
        return Self(
            symbol: "exclamationmark.triangle.fill",
            message: problem.message,
            action: problem == .noAnswer ? .tryAgain : .dismiss
        )
    }

    static func block(
        _ reason: InputBlockReason,
        nextStep: (InputBlockReason) -> LocalizedStringResource
    ) -> Self {
        Self(
            symbol: reason.systemImage,
            message: reason.title,
            nextStep: reason == .sharingStopped ? nil : nextStep(reason)
        )
    }

    static func surface(_ message: LocalizedStringResource) -> Self {
        Self(symbol: "display.trianglebadge.exclamationmark", message: message, action: .dismiss)
    }
}

struct WindowsNoticeRow: View {
    static let scrollID = "windows.notice"

    let notice: WindowsNotice
    let tryAgain: () -> Void
    let dismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = kitRowLayout(for: dynamicTypeSize)
        layout {
            HStack(alignment: .firstTextBaseline, spacing: KitMetrics.tileGap) {
                Image(systemName: notice.symbol)
                    .foregroundStyle(KitPalette.standard.textCaution.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.message)
                        .foregroundStyle(palette.textPrimary.color)
                    if let nextStep = notice.nextStep {
                        Text(nextStep)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            switch notice.action {
            case .tryAgain: button("Try Again", action: tryAgain)
            case .dismiss: button("Dismiss", action: dismiss)
            case nil: EmptyView()
            }
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .kitAnnouncing(notice.message, isInitial: true)
        .accessibilityIdentifier("windows.notice")
    }

    private func button(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
