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

    var body: some View {
        VStack(spacing: 8) {
            modifierStrip
            keyRow(showingSymbols ? Self.digitRow : Self.letterRow1)
            keyRow(showingSymbols ? Self.symbolRow2 : Self.letterRow2)
            HStack(spacing: 4) {
                keyRow(showingSymbols ? Self.symbolRow3 : Self.letterRow3)
                flexibleActionKey("⌫", scancode: MacKeycodeMap.deleteBackward, minWidth: 36, maxWidth: 48)
            }
            bottomRow
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .coordinateSpace(name: Self.coordinateSpaceName)
    }

    private var modifierStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                actionKey("Esc", scancode: MacKeycodeMap.escape, minWidth: 44)
                actionKey("Tab", scancode: MacKeycodeMap.tab, minWidth: 44)
                modifierButton("⌃ Ctrl", modifier: .control)
                modifierButton("⌥ Opt", modifier: .option)
                modifierButton("⌘ Cmd", modifier: .command)
                modifierButton("⇧ Shift", modifier: .shift)
                systemActionButton("Spotlight", action: .spotlight)
                systemActionButton("Spaces", action: .missionControl)
            }
        }
    }

    private var bottomRow: some View {
        let toggleLabel = showingSymbols ? "ABC" : "123"
        return HStack(spacing: 4) {
            Button {
                showingSymbols.toggle()
            } label: {
                Text(toggleLabel)
                    .font(.caption.weight(.semibold))
                    .frame(width: 40, height: 36)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .background(keyFrameReporter(for: toggleLabel))
            }
            .buttonStyle(.plain)
            flexibleActionKey("Space", scancode: MacKeycodeMap.space, minWidth: 56, maxWidth: .infinity)
            fixedBottomKey("⏎", scancode: MacKeycodeMap.returnKey, width: 40)
            fixedBottomKey("←", scancode: MacKeycodeMap.leftArrow, width: 30)
            fixedBottomKey("↓", scancode: MacKeycodeMap.downArrow, width: 30)
            fixedBottomKey("↑", scancode: MacKeycodeMap.upArrow, width: 30)
            fixedBottomKey("→", scancode: MacKeycodeMap.rightArrow, width: 30)
        }
    }

    private func fixedBottomKey(_ label: String, scancode: UInt16, width: CGFloat) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(width: width, height: 36)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .background(keyFrameReporter(for: label))
        }
        .buttonStyle(.plain)
    }

    private func flexibleActionKey(
        _ label: String,
        scancode: UInt16,
        minWidth: CGFloat,
        maxWidth: CGFloat
    ) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: 36)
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

    private func keyRow(_ keys: [KeyCap]) -> some View {
        HStack(spacing: 4) {
            ForEach(keys) { key in
                Button {
                    Task {
                        await store.tapOnScreenKey(scancode: key.scancode, extraModifiers: key.extraModifiers)
                    }
                } label: {
                    Text(key.label)
                        .font(.subheadline.weight(.medium))
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 38)
                        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionKey(_ label: String, scancode: UInt16, minWidth: CGFloat) -> some View {
        Button {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(minWidth: minWidth, minHeight: 36)
                .padding(.horizontal, 6)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func modifierButton(_ label: String, modifier: KeyModifiers) -> some View {
        let isActive = store.keyboardForwarder.onScreenModifiers.contains(modifier)
        return Button(label) {
            store.toggleOnScreenModifier(modifier)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(
            isActive ? Color.accentColor : Color(.tertiarySystemBackground),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .foregroundStyle(isActive ? Color.white : Color.primary)
    }

    private func systemActionButton(_ label: String, action: SystemAction) -> some View {
        Button(label) {
            Task { await store.triggerSystemAction(action) }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}
