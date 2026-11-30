import CoreProtocol
import SwiftUI

struct MacKeyboardView: View {
    let store: WorkspaceStore

    private struct KeyCap: Identifiable {
        let id: String
        let label: String
        let scancode: UInt16
    }

    private let row1: [KeyCap] = [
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

    private let row2: [KeyCap] = [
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

    private let row3: [KeyCap] = [
        KeyCap(id: "z", label: "Z", scancode: MacKeycodeMap.keyZ),
        KeyCap(id: "x", label: "X", scancode: MacKeycodeMap.keyX),
        KeyCap(id: "c", label: "C", scancode: MacKeycodeMap.keyC),
        KeyCap(id: "v", label: "V", scancode: MacKeycodeMap.keyV),
        KeyCap(id: "b", label: "B", scancode: MacKeycodeMap.keyB),
        KeyCap(id: "n", label: "N", scancode: 0x2D),
        KeyCap(id: "m", label: "M", scancode: 0x2E)
    ]

    var body: some View {
        VStack(spacing: 8) {
            modifierStrip
            keyRow(row1)
            keyRow(row2)
            HStack(spacing: 6) {
                keyRow(row3)
                actionKey("⌫", scancode: MacKeycodeMap.deleteBackward, minWidth: 44)
            }
            bottomRow
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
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
        HStack(spacing: 6) {
            actionKey("Space", scancode: MacKeycodeMap.space, minWidth: 110)
            actionKey("⏎", scancode: MacKeycodeMap.returnKey, minWidth: 48)
            actionKey("←", scancode: MacKeycodeMap.leftArrow, minWidth: 34)
            actionKey("↓", scancode: MacKeycodeMap.downArrow, minWidth: 34)
            actionKey("↑", scancode: MacKeycodeMap.upArrow, minWidth: 34)
            actionKey("→", scancode: MacKeycodeMap.rightArrow, minWidth: 34)
        }
    }

    private func keyRow(_ keys: [KeyCap]) -> some View {
        HStack(spacing: 5) {
            ForEach(keys) { key in
                Button(key.label) {
                    Task { await store.tapOnScreenKey(scancode: key.scancode) }
                }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func actionKey(_ label: String, scancode: UInt16, minWidth: CGFloat) -> some View {
        Button(label) {
            Task { await store.tapOnScreenKey(scancode: scancode) }
        }
        .font(.caption.weight(.semibold))
        .frame(minWidth: minWidth, minHeight: 36)
        .padding(.horizontal, 6)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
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
