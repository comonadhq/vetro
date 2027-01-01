import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct MacKeyboardKeyFace: Equatable {
    let text: String
    let systemImage: String?
    let caption: String?
    var isSpecial = true
    let spokenName: LocalizedStringResource

    static let click = Self(text: String(localized: "Click"), spokenName: "Space")

    private init(
        text: String,
        systemImage: String? = nil,
        caption: String? = nil,
        isSpecial: Bool = true,
        spokenName: LocalizedStringResource
    ) {
        self.text = text
        self.systemImage = systemImage
        self.caption = caption
        self.isSpecial = isSpecial
        self.spokenName = spokenName
    }

    init(role: MacKeyboardView.Role, isShifted: Bool = false) {
        switch role {
        case let .type(cap) where cap.label == "Space":
            self.init(text: "space", isSpecial: false, spokenName: "Space")
        case let .type(cap):
            if let named = Self.namedKeys[cap.label] {
                self.init(
                    text: "",
                    systemImage: named.systemImage,
                    caption: named.caption,
                    spokenName: named.spoken
                )
            } else {
                let label = isShifted ? MacKeyboardView.KeyCap.shiftedLabels[cap.label] ?? cap.label : cap.label
                self.init(
                    text: label,
                    isSpecial: label.count > 1,
                    spokenName: LocalizedStringResource(stringLiteral: label)
                )
            }
        case let .modifier(modifier):
            let spec = Self.modifierSpec(modifier)
            self.init(text: "", systemImage: spec.word, caption: spec.word, spokenName: spec.spoken)
        case let .system(action):
            let names = Self.systemActionNames(action)
            self.init(text: "", systemImage: names.systemImage, spokenName: names.spoken)
        case .dictation:
            self.init(text: "", systemImage: "mic.fill", spokenName: "Start Dictation")
        case let .dictationLanguage(code):
            self.init(text: code, spokenName: "Dictation Language")
        case .function:
            self.init(text: "fn", caption: "#+=", spokenName: "Function Keys")
        }
    }

    private struct NamedKey {
        let systemImage: String
        let caption: String?
        let spoken: LocalizedStringResource
    }

    private static let namedKeys: [String: NamedKey] = [
        "⇥": NamedKey(systemImage: "arrow.right.to.line", caption: "tab", spoken: "Tab"),
        "⌫": NamedKey(systemImage: "delete.left", caption: "delete", spoken: "Delete"),
        "⏎": NamedKey(systemImage: "return", caption: "return", spoken: "Return"),
        "←": NamedKey(systemImage: "arrow.left", caption: nil, spoken: "Left Arrow"),
        "→": NamedKey(systemImage: "arrow.right", caption: nil, spoken: "Right Arrow"),
        "↑": NamedKey(systemImage: "arrow.up", caption: nil, spoken: "Up Arrow"),
        "↓": NamedKey(systemImage: "arrow.down", caption: nil, spoken: "Down Arrow"),
        "⌦": NamedKey(systemImage: "delete.right", caption: "delete", spoken: "Forward Delete"),
        "↖": NamedKey(systemImage: "arrow.up.left", caption: "home", spoken: "Home Key"),
        "↘": NamedKey(systemImage: "arrow.down.right", caption: "end", spoken: "End Key"),
        "⇞": NamedKey(systemImage: "arrow.up.to.line", caption: "pg up", spoken: "Page Up"),
        "⇟": NamedKey(systemImage: "arrow.down.to.line", caption: "pg dn", spoken: "Page Down")
    ]

    private static func modifierSpec(_ modifier: KeyModifiers) -> (word: String, spoken: LocalizedStringResource) {
        if modifier == .control {
            ("control", "Control")
        } else if modifier == .option {
            ("option", "Option")
        } else if modifier == .command {
            ("command", "Command")
        } else {
            ("shift", "Shift")
        }
    }

    private struct SystemActionFace {
        let systemImage: String
        let spoken: LocalizedStringResource
    }

    private static func systemActionNames(_ action: SystemAction) -> SystemActionFace {
        if let media = mediaActionNames(action) {
            return media
        }
        switch action {
        case .spotlight: return SystemActionFace(
                systemImage: "magnifyingglass",
                spoken: "Spotlight"
            )
        case .missionControl: return SystemActionFace(
                systemImage: "rectangle.3.group",
                spoken: "Mission Control"
            )
        case .spaceLeft: return SystemActionFace(
                systemImage: "arrow.left.square",
                spoken: "Previous Space"
            )
        case .spaceRight: return SystemActionFace(
                systemImage: "arrow.right.square",
                spoken: "Next Space"
            )
        case .appSwitcher: return SystemActionFace(
                systemImage: "square.on.square",
                spoken: "App Switcher"
            )
        case .appExpose: return SystemActionFace(
                systemImage: "rectangle.on.rectangle",
                spoken: "App Exposé"
            )
        case .showDesktop: return SystemActionFace(
                systemImage: "macwindow.on.rectangle",
                spoken: "Show Desktop"
            )
        case .showApps: return SystemActionFace(systemImage: "square.grid.3x3", spoken: "Apps")
        case .brightnessDown, .brightnessUp, .mediaPrevious, .mediaPlayPause,
             .mediaNext, .volumeMute, .volumeDown, .volumeUp:
            preconditionFailure("Unhandled media system action \(action)")
        }
    }

    private static func mediaActionNames(_ action: SystemAction) -> SystemActionFace? {
        switch action {
        case .brightnessDown: SystemActionFace(
                systemImage: "sun.min",
                spoken: "Brightness Down"
            )
        case .brightnessUp: SystemActionFace(
                systemImage: "sun.max",
                spoken: "Brightness Up"
            )
        case .mediaPrevious: SystemActionFace(
                systemImage: "backward.fill",
                spoken: "Previous Track"
            )
        case .mediaPlayPause: SystemActionFace(
                systemImage: "playpause.fill",
                spoken: "Play or Pause"
            )
        case .mediaNext: SystemActionFace(systemImage: "forward.fill", spoken: "Next Track")
        case .volumeMute: SystemActionFace(systemImage: "speaker.slash.fill", spoken: "Mute")
        case .volumeDown: SystemActionFace(
                systemImage: "speaker.wave.1.fill",
                spoken: "Volume Down"
            )
        case .volumeUp: SystemActionFace(
                systemImage: "speaker.wave.3.fill",
                spoken: "Volume Up"
            )
        case .spotlight, .missionControl, .spaceLeft, .spaceRight,
             .appSwitcher, .appExpose, .showDesktop, .showApps:
            nil
        }
    }
}

struct MacKeyboardKeyCapView: View {
    let face: MacKeyboardKeyFace
    let size: CGSize
    let isActive: Bool
    let isPressed: Bool
    let isFloating: Bool
    var activeTint = KitTint.blue

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isClick: Bool {
        face == .click
    }

    var body: some View {
        VStack(spacing: 1) {
            if let systemImage = face.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: min(17, size.height * 0.42), weight: .medium))
            } else {
                Text(face.text)
                    .font(.system(size: textSize, weight: face.isSpecial ? .medium : .regular))
            }
            if let caption = face.caption, size.width >= 44 {
                Text(caption)
                    .padding(.horizontal, 2)
                    .font(.system(size: min(10, size.height * 0.26), weight: .medium))
                    .opacity(0.75)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(isActive || isClick ? Color.white : palette.textPrimary.color)
        .frame(width: size.width, height: size.height)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(fill.opacity(isFloating ? 0.86 : 1))
                .shadow(color: DeckPalette.keyShadow.color, radius: 0, x: 0, y: 1)
        }
        .scaleEffect(isPressed && !reduceMotion ? 1.06 : 1)
        .animation(isPressed ? nil : .easeOut(duration: 0.14), value: isPressed)
    }

    private var fill: Color {
        if isClick {
            return isPressed ? DeckPalette.pressedClickKey.color : DeckPalette.clickKey.color
        }
        if isActive {
            return activeTint.color
        }
        return face.isSpecial != isPressed ? DeckPalette.specialKey.color : DeckPalette.key.color
    }

    private var textSize: CGFloat {
        let isCharacter = face.text.count == 1 && !face.isSpecial
        return isCharacter ? min(22, size.height * 0.5) : min(15, size.height * 0.38)
    }
}

extension ClientDictationState {
    var microphoneTint: KitTint {
        isMicrophoneOpen ? .red : .blue
    }
}
