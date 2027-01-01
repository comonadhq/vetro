import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct WindowPicturesCard: View {
    let store: WorkspaceStore
    let displays: [DisplayDescriptor]
    let onOpenMacUpdate: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        KitSection(footer: store.canArrangeWindows ? "Moved windows go back when the Session ends." : nil) {
            if store.isWindowArrangementKnownToMac {
                tiles
                if let board = shownBoard, board.isTwoActive, store.canArrangeWindows {
                    ForEach(Array(board.pair.enumerated()), id: \.offset) { half, window in
                        WindowHalfRow(store: store, half: half, window: window, split: split)
                    }
                }
            } else {
                oldMacRow
            }
            if let notice {
                WindowsNoticeRow(notice: notice, tryAgain: store.loadWindows, dismiss: store.dismissWindowsProblem)
                    .id(WindowsNoticeRow.scrollID)
            }
        }
    }

    private var tiles: some View {
        let layout = kitRowLayout(for: dynamicTypeSize)
        return layout {
            WindowPictureTile(
                title: "One Window",
                names: shownBoard?.windows.first.map { WindowNames.text(for: [$0.window]) },
                hint: "This window fills the display.",
                isActive: shownBoard?.isOneActive == true,
                isWorking: store.windows.arranging?.work == .one,
                picture: WindowPicture(
                    shape: shape,
                    panes: 1,
                    split: split,
                    apps: shownBoard?.windows.prefix(1).map { store.artwork(for: $0.window) } ?? []
                ),
                action: store.tapOneWindow
            )
            .disabled(shownBoard?.windows.isEmpty != false)
            .accessibilityIdentifier("windows.one")
            WindowPictureTile(
                title: Self.titleOfTwo(split),
                names: shownBoard.flatMap { $0.pair.count == 2 ? WindowNames.text(for: $0.pair) : nil },
                hint: "These windows share the display.",
                isActive: shownBoard?.isTwoActive == true,
                isWorking: store.windows.arranging?.work == .two,
                picture: WindowPicture(
                    shape: shape, panes: 2, split: split, apps: shownBoard?.pair.map { store.artwork(for: $0) } ?? []
                ),
                action: store.tapTwoWindows
            )
            .disabled(shownBoard?.pair.count != 2 || !store.canArrangeWindows)
            .accessibilityIdentifier("windows.two")
        }
        .disabled(!store.isWindowTapPossible)
        .redacted(reason: isFirstLoad ? .placeholder : [])
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    static func titleOfTwo(_ split: TwoWindowSplit) -> LocalizedStringResource {
        switch split {
        case .sideBySide: "Side by Side"
        case .stacked: "One Above the Other"
        }
    }

    private var oldMacRow: some View {
        let update = store.supportsHostRemoteUpdate ? onOpenMacUpdate : nil
        return KitRow(
            glyph: KitRowGlyph(systemImage: "arrow.down.circle", tint: .blue),
            title: "Update Vetro on this Mac",
            subtitle: "The version on the Mac is too old for this.",
            action: update
        )
        .accessibilityIdentifier("windows.oldMac")
    }

    private var shownBoard: WindowBoard? {
        store.hidesWindowNames ? nil : store.windows.board
    }

    private var isFirstLoad: Bool {
        store.windows.board == nil && store.windows.listID != nil
    }

    private var shape: CGSize {
        guard let display = displays.first(where: { $0.id == store.arrangedDisplayID }) else {
            return CGSize(width: 16, height: 10)
        }
        return CGSize(width: CGFloat(display.width), height: CGFloat(display.height))
    }

    private var split: TwoWindowSplit {
        TwoWindowSplit(width: shape.width, height: shape.height)
    }

    private var notice: WindowsNotice? {
        if let problem = store.windows.problem {
            return .problem(problem, nextStep: store.nextStep(for:))
        }
        let surface = store.displayFocusState.surfaceNoticeBanner.map(WindowsNotice.surface)
        guard let block = store.windowBlock else {
            return surface
        }
        let blocked = WindowsNotice.block(block, nextStep: store.nextStep(for:))
        return store.hidesWindowNames ? blocked : surface ?? blocked
    }
}

struct WindowPicture: View {
    let shape: CGSize
    let panes: Int
    let split: TwoWindowSplit
    let apps: [MacAppArtwork]

    private static let box = CGSize(width: 110, height: 72)
    private static let gap: CGFloat = 3

    var body: some View {
        let size = Self.size(of: shape)
        let layout = split == .sideBySide
            ? AnyLayout(HStackLayout(spacing: Self.gap))
            : AnyLayout(VStackLayout(spacing: Self.gap))
        layout {
            ForEach(0 ..< panes, id: \.self) { index in
                RoundedRectangle(cornerRadius: KitRadius.small / 2)
                    .fill(KitTint.indigo.color.gradient)
                    .overlay {
                        if apps.count == panes {
                            let tile = min(size.width, size.height, panes == 1 ? 40 : 32) - 9
                            if tile >= 12 {
                                MacAppTile(artwork: apps[index], size: tile)
                            }
                        }
                    }
            }
        }
        .padding(Self.gap)
        .frame(width: size.width, height: size.height)
        .overlay {
            RoundedRectangle(cornerRadius: KitRadius.small)
                .strokeBorder(palette.textSecondary.color, lineWidth: 1)
        }
        .frame(height: Self.box.height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    static func size(of shape: CGSize) -> CGSize {
        guard shape.width > 0, shape.height > 0 else {
            return box
        }
        let scale = min(box.width / shape.width, box.height / shape.height)
        return CGSize(width: shape.width * scale, height: shape.height * scale)
    }
}

private struct WindowPictureTile: View {
    let title: LocalizedStringResource
    let names: String?
    let hint: LocalizedStringResource
    let isActive: Bool
    let isWorking: Bool
    let picture: WindowPicture
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.redactionReasons) private var redactionReasons
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                WorkIndicator(isWorking: isWorking) { picture }
                KitChoiceTitle(title: title, isSelected: isActive)
                Text(verbatim: names ?? (redactionReasons.isEmpty ? "" : "Vetro"))
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .foregroundStyle(palette.textPrimary.color)
            .kitChoiceTile(isSelected: isActive)
            .opacity(isEnabled || isWorking ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: names ?? ""))
        .accessibilityHint(Text(hint))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

struct WorkIndicator<Content: View>: View {
    let isWorking: Bool
    @ViewBuilder let content: Content

    @State private var isLate = false

    private static var pause: Duration {
        .milliseconds(300)
    }

    var body: some View {
        content
            .opacity(isWorking && isLate ? 0 : 1)
            .overlay {
                if isWorking, isLate {
                    ProgressView()
                        .accessibilityHidden(true)
                }
            }
            .task(id: isWorking) {
                isLate = false
                guard isWorking else {
                    return
                }
                try? await Task.sleep(for: Self.pause)
                isLate = !Task.isCancelled
            }
    }
}

struct WindowHalfRow: View {
    let store: WorkspaceStore
    let half: Int
    let window: WindowDescriptor
    let split: TwoWindowSplit

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52

    var body: some View {
        let row = ShownWindow(window: window, isHere: true)
        Menu {
            ForEach(store.shownWindows) { choice in
                Button {
                    store.chooseWindow(choice.window.identity, forHalf: half)
                } label: {
                    if let image = store.artwork(for: choice.window).image {
                        Image(decorative: image, scale: 3).renderingMode(.original)
                    }
                    Text(verbatim: choice.title)
                    if let app = choice.app {
                        Text(verbatim: app)
                    }
                }
            }
        } label: {
            HStack(spacing: KitMetrics.tileGap) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(KitTint.indigo.color)
                    .environment(\.layoutDirection, .leftToRight)
                WindowNameText(window: row)
                WorkIndicator(isWorking: store.windows.arranging?.work == .half(half)) {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!store.isWindowTapPossible)
        .accessibilityLabel(Text(Self.sideName(split: split, half: half)))
        .accessibilityValue(Text(verbatim: row.spokenName))
        .accessibilityIdentifier("windows.half.\(half)")
    }

    static func sideName(split: TwoWindowSplit, half: Int) -> LocalizedStringResource {
        switch (split, half) {
        case (.sideBySide, 0): "Left half"
        case (.sideBySide, _): "Right half"
        case (.stacked, 0): "Top half"
        case (.stacked, _): "Bottom half"
        }
    }

    private var symbol: String {
        switch (split, half) {
        case (.sideBySide, 0): "rectangle.lefthalf.filled"
        case (.sideBySide, _): "rectangle.righthalf.filled"
        case (.stacked, 0): "rectangle.tophalf.filled"
        case (.stacked, _): "rectangle.bottomhalf.filled"
        }
    }
}
