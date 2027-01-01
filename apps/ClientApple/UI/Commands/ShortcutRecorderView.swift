import CoreProtocol
import SwiftUI
import UIKit

private let palette = KitPalette.standard

struct ShortcutRecorderView: View {
    let old: OwnShortcut?
    let showsName: Bool
    let onSave: (OwnShortcut) -> Void

    @State private var recording: ShortcutRecording
    @State private var name: String
    @State private var layer = MacKeyboardView.Layer.base
    @FocusState private var isNameFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private static let keysHeight: CGFloat = 314
    private static let widestKeys: CGFloat = 632

    init(old: OwnShortcut?, showsName: Bool = true, onSave: @escaping (OwnShortcut) -> Void) {
        self.old = old
        self.showsName = showsName
        self.onSave = onSave
        _recording = State(initialValue: ShortcutRecording(old?.keyStroke))
        _name = State(initialValue: old?.name ?? "")
    }

    var body: some View {
        let layout = verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
        layout {
            ScrollView {
                form
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: verticalSizeClass == .compact ? 280 : KitMetrics.sheetWidth)
            keys
        }
        .padding(.horizontal, verticalSizeClass == .compact ? 16 : 0)
        .ignoresSafeArea(verticalSizeClass == .compact ? [] : .keyboard, edges: .bottom)
        .background {
            HardwareChordReader(isActive: !isNameFocused) { usage, characters, modifiers in
                recording.pressHardware(hidUsage: usage, characters: characters, modifiers: modifiers)
            }
            .frame(width: 0, height: 0)
        }
    }

    private var form: some View {
        VStack(spacing: 12) {
            chord
            if showsName {
                TextField("Name", text: $name, prompt: Text("Name (Optional)"))
                    .focused($isNameFocused)
                    .submitLabel(.done)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(palette.card.color, in: .rect(cornerRadius: KitRadius.tile, style: .continuous))
                    .accessibilityIdentifier("shortcutRecorder.name")
            }
            Button {
                if let stroke = recording.keyStroke {
                    onSave(OwnShortcut(name: name, keyStroke: stroke))
                }
            } label: {
                Text("Save Key")
                    .font(.headline)
                    .foregroundStyle(palette.textAction.color)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(palette.card.color, in: .rect(cornerRadius: KitRadius.tile, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(recording.keyStroke == nil)
            .opacity(recording.keyStroke == nil ? 0.45 : 1)
            .accessibilityIdentifier("shortcutRecorder.save")
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 8)
    }

    private var chord: some View {
        let shown = recording.keyStroke?.shown
        return Group {
            if let shown {
                Text(verbatim: shown.legend)
                    .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
            } else {
                Text("Press the keys of the shortcut.")
                    .font(.body)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .foregroundStyle(palette.textPrimary.color)
        .frame(maxWidth: .infinity, minHeight: 76)
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.tile, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shortcut")
        .accessibilityValue(shown.map { Text(verbatim: $0.spokenName) } ?? Text("Press the keys of the shortcut."))
        .accessibilityIdentifier("shortcutRecorder.chord")
    }

    private var keys: some View {
        GeometryReader { proxy in
            let panel = CGRect(origin: .zero, size: proxy.size)
            let plan = KeyboardPlan(
                placement: KeyboardPlacement(arrangement: .block, panels: [panel]),
                layer: layer,
                toolbar: .default
            )
            ZStack(alignment: .topLeading) {
                ForEach(plan.keys) { placed in
                    keyButton(placed.key, size: placed.frame.size)
                        .offset(x: placed.frame.minX, y: placed.frame.minY)
                }
            }
        }
        .frame(maxWidth: Self.widestKeys)
        .frame(maxHeight: Self.keysHeight)
        .background(DeckPalette.keyboardPanel.color)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .layoutPriority(verticalSizeClass == .compact ? 0 : 1)
    }

    private func keyButton(_ key: MacKeyboardView.Key, size: CGSize) -> some View {
        let canRecord = ShortcutRecording.canRecord(key.role)
        let face = MacKeyboardKeyFace(role: key.role, isShifted: recording.modifiers.contains(.shift))
        return Button {
            press(key.role)
        } label: {
            MacKeyboardKeyCapView(
                face: face,
                size: size,
                isActive: isActive(key.role),
                isPressed: false,
                isFloating: false
            )
            .contentShape(.rect.inset(by: -3))
        }
        .buttonStyle(.plain)
        .disabled(!canRecord)
        .opacity(canRecord ? 1 : 0.35)
        .accessibilityLabel(Text(face.spokenName))
        .accessibilityAddTraits(isActive(key.role) ? [.isSelected] : [])
        .accessibilityIdentifier("shortcutRecorder.key.\(key.id)")
    }

    private func isActive(_ role: MacKeyboardView.Role) -> Bool {
        switch role {
        case let .modifier(modifier): recording.modifiers.contains(modifier)
        case let .type(cap): recording.isChosen(cap)
        case .function: layer == .function
        case .system, .dictation, .dictationLanguage: false
        }
    }

    private func press(_ role: MacKeyboardView.Role) {
        isNameFocused = false
        if role == .function {
            layer = layer == .base ? .function : .base
        } else {
            recording.press(role)
        }
    }
}

private struct HardwareChordReader: UIViewRepresentable {
    let isActive: Bool
    let onPress: (UInt16, String, KeyModifiers) -> Void

    final class Reader: UIView {
        var onPress: ((UInt16, String, KeyModifiers) -> Void)?

        override var canBecomeFirstResponder: Bool {
            true
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let keys = presses.compactMap(\.key)
            guard !keys.isEmpty else {
                super.pressesBegan(presses, with: event)
                return
            }
            for key in keys {
                onPress?(
                    UInt16(truncatingIfNeeded: key.keyCode.rawValue),
                    key.charactersIgnoringModifiers,
                    PhysicalKeyboardResponderView.mapModifiers(key.modifierFlags)
                )
            }
        }
    }

    func makeUIView(context _: Context) -> Reader {
        Reader()
    }

    func updateUIView(_ reader: Reader, context _: Context) {
        reader.onPress = onPress
        Task { @MainActor in
            if isActive, reader.window != nil, !reader.isFirstResponder {
                reader.becomeFirstResponder()
            }
        }
    }
}
