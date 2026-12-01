import CoreProtocol
import SwiftUI

struct MacKeyboardKeyFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

struct MacKeyboardView: View {
    static let coordinateSpaceName = "MacKeyboardView"
    let store: WorkspaceStore
    @State private var showingSymbols = false

    struct KeyCap: Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        let scancode: UInt16
        let extraModifiers: KeyModifiers

        init(id: String, label: String, scancode: UInt16, extraModifiers: KeyModifiers = []) {
            self.id = id
            self.label = label
            self.scancode = scancode
            self.extraModifiers = extraModifiers
        }
    }

    private struct KeyboardMetrics {
        let isNarrow: Bool
        let padding: CGFloat
        let rowSpacing: CGFloat
        let keySpacing: CGFloat
        let keyHeight: CGFloat
        let innerWidth: CGFloat
        let needsVerticalScroll: Bool

        init(size: CGSize) {
            let width = size.width > 0 ? size.width : 320
            let height = size.height > 0 ? size.height : 320
            isNarrow = width < 304
            padding = isNarrow ? 4 : 8
            rowSpacing = isNarrow ? 4 : 8
            keySpacing = isNarrow ? 2 : 4
            innerWidth = max(1, width - padding * 2)
            let rows: CGFloat = isNarrow ? 6 : 5
            let usableHeight = height - padding * 2 - rowSpacing * (rows - 1)
            let minimumHeight = padding * 2 + rowSpacing * (rows - 1) + rows * 24
            needsVerticalScroll = height < minimumHeight
            keyHeight = min(36, max(24, floor(usableHeight / rows)))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let metrics = KeyboardMetrics(size: proxy.size)
            Group {
                if metrics.needsVerticalScroll {
                    ScrollView(.vertical, showsIndicators: false) {
                        keyboardRows(metrics: metrics)
                    }
                } else {
                    keyboardRows(metrics: metrics)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .coordinateSpace(name: Self.coordinateSpaceName)
        }
    }

    private func keyboardRows(metrics: KeyboardMetrics) -> some View {
        VStack(spacing: metrics.rowSpacing) {
            modifierStrip(metrics: metrics)
            keyRow(showingSymbols ? Self.digitRow : Self.letterRow1, metrics: metrics)
            keyRow(showingSymbols ? Self.symbolRow2 : Self.letterRow2, metrics: metrics)
            HStack(spacing: metrics.keySpacing) {
                keyRow(showingSymbols ? Self.symbolRow3 : Self.letterRow3, metrics: metrics)
                flexibleActionKey(
                    "⌫",
                    scancode: MacKeycodeMap.deleteBackward,
                    minWidth: metrics.isNarrow ? 20 : 36,
                    maxWidth: metrics.isNarrow ? 28 : 48,
                    height: metrics.keyHeight
                )
            }
            if metrics.isNarrow {
                narrowBottomRows(metrics: metrics)
            } else {
                bottomRow(metrics: metrics)
            }
        }
        .padding(metrics.padding)
    }

    private func modifierStrip(metrics: KeyboardMetrics) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: metrics.isNarrow ? 4 : 6) {
                actionKey("Esc", scancode: MacKeycodeMap.escape, minWidth: 44, height: metrics.keyHeight)
                actionKey("Tab", scancode: MacKeycodeMap.tab, minWidth: 44, height: metrics.keyHeight)
                modifierButton("⌃ Ctrl", modifier: .control, height: metrics.keyHeight)
                modifierButton("⌥ Opt", modifier: .option, height: metrics.keyHeight)
                modifierButton("⌘ Cmd", modifier: .command, height: metrics.keyHeight)
                modifierButton("⇧ Shift", modifier: .shift, height: metrics.keyHeight)
                systemActionButton("Spotlight", action: .spotlight, height: metrics.keyHeight)
                systemActionButton("Spaces", action: .missionControl, height: metrics.keyHeight)
            }
        }
    }

    private func bottomRow(metrics: KeyboardMetrics) -> some View {
        let toggleLabel = showingSymbols ? "ABC" : "123"
        return HStack(spacing: metrics.keySpacing) {
            symbolToggleKey(label: toggleLabel, width: 40, height: metrics.keyHeight)
            flexibleActionKey(
                "Space",
                scancode: MacKeycodeMap.space,
                minWidth: 56,
                maxWidth: .infinity,
                height: metrics.keyHeight
            )
            fixedBottomKey("⏎", scancode: MacKeycodeMap.returnKey, width: 40, height: metrics.keyHeight)
            fixedBottomKey("←", scancode: MacKeycodeMap.leftArrow, width: 30, height: metrics.keyHeight)
            fixedBottomKey("↓", scancode: MacKeycodeMap.downArrow, width: 30, height: metrics.keyHeight)
            fixedBottomKey("↑", scancode: MacKeycodeMap.upArrow, width: 30, height: metrics.keyHeight)
            fixedBottomKey("→", scancode: MacKeycodeMap.rightArrow, width: 30, height: metrics.keyHeight)
        }
    }

    private func narrowBottomRows(metrics: KeyboardMetrics) -> some View {
        let toggleLabel = showingSymbols ? "ABC" : "123"
        let sideKeyWidth = floor(max(28, (metrics.innerWidth - metrics.keySpacing * 2) * 0.27))
        return VStack(spacing: metrics.rowSpacing) {
            HStack(spacing: metrics.keySpacing) {
                symbolToggleKey(label: toggleLabel, width: sideKeyWidth, height: metrics.keyHeight)
                flexibleActionKey(
                    "Space",
                    scancode: MacKeycodeMap.space,
                    minWidth: 0,
                    maxWidth: .infinity,
                    height: metrics.keyHeight
                )
                fixedBottomKey("⏎", scancode: MacKeycodeMap.returnKey, width: sideKeyWidth, height: metrics.keyHeight)
            }
            HStack(spacing: metrics.keySpacing) {
                flexibleActionKey(
                    "←",
                    scancode: MacKeycodeMap.leftArrow,
                    minWidth: 0,
                    maxWidth: .infinity,
                    height: metrics.keyHeight
                )
                flexibleActionKey(
                    "↓",
                    scancode: MacKeycodeMap.downArrow,
                    minWidth: 0,
                    maxWidth: .infinity,
                    height: metrics.keyHeight
                )
                flexibleActionKey(
                    "↑",
                    scancode: MacKeycodeMap.upArrow,
                    minWidth: 0,
                    maxWidth: .infinity,
                    height: metrics.keyHeight
                )
                flexibleActionKey(
                    "→",
                    scancode: MacKeycodeMap.rightArrow,
                    minWidth: 0,
                    maxWidth: .infinity,
                    height: metrics.keyHeight
                )
            }
        }
    }

    private func symbolToggleKey(label: String, width: CGFloat?, height: CGFloat) -> some View {
        Button {
            showingSymbols.toggle()
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(
                    minWidth: width ?? 0,
                    idealWidth: width,
                    maxWidth: width ?? .infinity,
                    minHeight: height,
                    maxHeight: height
                )
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .background(keyFrameReporter(for: label))
        }
        .buttonStyle(.plain)
    }

    private func fixedBottomKey(_ label: String, scancode: UInt16, width: CGFloat, height: CGFloat) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(width: width, height: height)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .background(keyFrameReporter(for: label))
        }
        .buttonStyle(.plain)
    }

    private func flexibleActionKey(
        _ label: String,
        scancode: UInt16,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        height: CGFloat
    ) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: height, maxHeight: height)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .background(keyFrameReporter(for: label))
        }
        .buttonStyle(.plain)
    }

    private func keyFrameReporter(for label: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: MacKeyboardKeyFramesKey.self,
                value: [label: proxy.frame(in: .named(Self.coordinateSpaceName))]
            )
        }
    }

    private func keyRow(_ keys: [KeyCap], metrics: KeyboardMetrics) -> some View {
        HStack(spacing: metrics.keySpacing) {
            ForEach(keys) { key in
                Button {
                    Task {
                        await store.tapOnScreenKey(scancode: key.scancode, extraModifiers: key.extraModifiers)
                    }
                } label: {
                    Text(key.label)
                        .font((metrics.isNarrow ? Font.caption : Font.subheadline).weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(
                            minWidth: 0,
                            maxWidth: .infinity,
                            minHeight: metrics.keyHeight,
                            maxHeight: metrics.keyHeight
                        )
                        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionKey(_ label: String, scancode: UInt16, minWidth: CGFloat, height: CGFloat) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(minWidth: minWidth, minHeight: height, maxHeight: height)
                .padding(.horizontal, 6)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func modifierButton(_ label: String, modifier: KeyModifiers, height: CGFloat) -> some View {
        let isActive = store.keyboardForwarder.onScreenModifiers.contains(modifier)
        return Button(label) {
            store.toggleOnScreenModifier(modifier)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(minHeight: min(34, height), maxHeight: height)
        .background(
            isActive ? Color.accentColor : Color(.tertiarySystemBackground),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .foregroundStyle(isActive ? Color.white : Color.primary)
    }

    private func systemActionButton(_ label: String, action: SystemAction, height: CGFloat) -> some View {
        Button(label) {
            Task { await store.triggerSystemAction(action) }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(minHeight: min(34, height), maxHeight: height)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension MacKeyboardView {
    static let letterRow1: [KeyCap] = [
        KeyCap(id: "q", label: "Q", scancode: MacKeycodeMap.keyQ),
        KeyCap(id: "w", label: "W", scancode: MacKeycodeMap.keyW),
        KeyCap(id: "e", label: "E", scancode: MacKeycodeMap.keyE),
        KeyCap(id: "r", label: "R", scancode: MacKeycodeMap.keyR),
        KeyCap(id: "t", label: "T", scancode: MacKeycodeMap.keyT),
        KeyCap(id: "y", label: "Y", scancode: MacKeycodeMap.keyY),
        KeyCap(id: "u", label: "U", scancode: 0x20),
        KeyCap(id: "i", label: "I", scancode: 0x22),
        KeyCap(id: "o", label: "O", scancode: 0x1F),
        KeyCap(id: "p", label: "P", scancode: 0x23)
    ]

    static let letterRow2: [KeyCap] = [
        KeyCap(id: "a", label: "A", scancode: MacKeycodeMap.keyA),
        KeyCap(id: "s", label: "S", scancode: MacKeycodeMap.keyS),
        KeyCap(id: "d", label: "D", scancode: MacKeycodeMap.keyD),
        KeyCap(id: "f", label: "F", scancode: MacKeycodeMap.keyF),
        KeyCap(id: "g", label: "G", scancode: MacKeycodeMap.keyG),
        KeyCap(id: "h", label: "H", scancode: MacKeycodeMap.keyH),
        KeyCap(id: "j", label: "J", scancode: 0x26),
        KeyCap(id: "k", label: "K", scancode: 0x28),
        KeyCap(id: "l", label: "L", scancode: 0x25)
    ]

    static let letterRow3: [KeyCap] = [
        KeyCap(id: "z", label: "Z", scancode: MacKeycodeMap.keyZ),
        KeyCap(id: "x", label: "X", scancode: MacKeycodeMap.keyX),
        KeyCap(id: "c", label: "C", scancode: MacKeycodeMap.keyC),
        KeyCap(id: "v", label: "V", scancode: MacKeycodeMap.keyV),
        KeyCap(id: "b", label: "B", scancode: MacKeycodeMap.keyB),
        KeyCap(id: "n", label: "N", scancode: 0x2D),
        KeyCap(id: "m", label: "M", scancode: 0x2E)
    ]

    static let digitRow: [KeyCap] = [
        KeyCap(id: "1", label: "1", scancode: 0x12),
        KeyCap(id: "2", label: "2", scancode: 0x13),
        KeyCap(id: "3", label: "3", scancode: 0x14),
        KeyCap(id: "4", label: "4", scancode: 0x15),
        KeyCap(id: "5", label: "5", scancode: 0x17),
        KeyCap(id: "6", label: "6", scancode: 0x16),
        KeyCap(id: "7", label: "7", scancode: 0x1A),
        KeyCap(id: "8", label: "8", scancode: 0x1C),
        KeyCap(id: "9", label: "9", scancode: 0x19),
        KeyCap(id: "0", label: "0", scancode: 0x1D)
    ]

    static let symbolRow2: [KeyCap] = [
        KeyCap(id: "-", label: "-", scancode: 0x1B),
        KeyCap(id: "/", label: "/", scancode: 0x2C),
        KeyCap(id: ":", label: ":", scancode: 0x29, extraModifiers: [.shift]),
        KeyCap(id: ";", label: ";", scancode: 0x29),
        KeyCap(id: "(", label: "(", scancode: 0x19, extraModifiers: [.shift]),
        KeyCap(id: ")", label: ")", scancode: 0x1D, extraModifiers: [.shift]),
        KeyCap(id: "$", label: "$", scancode: 0x15, extraModifiers: [.shift]),
        KeyCap(id: "&", label: "&", scancode: 0x1A, extraModifiers: [.shift]),
        KeyCap(id: "@", label: "@", scancode: 0x13, extraModifiers: [.shift]),
        KeyCap(id: "\"", label: "\"", scancode: 0x27, extraModifiers: [.shift])
    ]

    static let symbolRow3: [KeyCap] = [
        KeyCap(id: ".", label: ".", scancode: 0x2F),
        KeyCap(id: ",", label: ",", scancode: 0x2B),
        KeyCap(id: "?", label: "?", scancode: 0x2C, extraModifiers: [.shift]),
        KeyCap(id: "!", label: "!", scancode: 0x12, extraModifiers: [.shift]),
        KeyCap(id: "'", label: "'", scancode: 0x27),
        KeyCap(id: "_", label: "_", scancode: 0x1B, extraModifiers: [.shift]),
        KeyCap(id: "+", label: "+", scancode: 0x18, extraModifiers: [.shift]),
        KeyCap(id: "=", label: "=", scancode: 0x18),
        KeyCap(id: "#", label: "#", scancode: 0x14, extraModifiers: [.shift])
    ]

    static var symbolLayerKeys: [KeyCap] {
        digitRow + symbolRow2 + symbolRow3
    }
}
