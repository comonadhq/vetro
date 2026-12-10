import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct MacKeyboardKeyFace {
    let text: String
    let systemImage: String?
    let caption: String?
    let isSpecial: Bool
    let spokenName: LocalizedStringResource
    let frameName: String

    init(role: MacKeyboardView.Role) {
        switch role {
        case let .type(cap) where cap.label == "Space":
            text = "space"
            systemImage = nil
            caption = nil
            isSpecial = false
            spokenName = "Space"
            frameName = cap.label
        case let .type(cap):
            let named = Self.namedKeys[cap.label]
            text = named == nil ? cap.label : ""
            systemImage = named?.systemImage
            caption = named?.caption
            isSpecial = named != nil || cap.label.count > 1
            spokenName = named?.spoken ?? LocalizedStringResource(stringLiteral: cap.label)
            frameName = cap.label
        case let .modifier(key):
            let spec = Self.modifierSpec(key.modifier)
            text = ""
            systemImage = spec.word
            caption = spec.word
            isSpecial = true
            spokenName = spec.spoken
            frameName = spec.word
        case let .system(action):
            let names = Self.systemActionNames(action)
            text = ""
            systemImage = names.systemImage
            caption = nil
            isSpecial = true
            spokenName = names.spoken
            frameName = names.frameName
        case let .page(page):
            let names = Self.pageNames(page)
            text = names.face
            systemImage = nil
            caption = nil
            isSpecial = true
            spokenName = names.spoken
            frameName = names.face
        case .functionRowToggle:
            text = "fn"
            systemImage = "globe"
            caption = nil
            isSpecial = true
            spokenName = "Function Keys"
            frameName = "fn"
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
        "↓": NamedKey(systemImage: "arrow.down", caption: nil, spoken: "Down Arrow")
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
        let frameName: String
    }

    private static func systemActionNames(_ action: SystemAction) -> SystemActionFace {
        if let media = mediaActionNames(action) {
            return media
        }
        switch action {
        case .spotlight: return SystemActionFace(
                systemImage: "magnifyingglass",
                spoken: "Spotlight",
                frameName: "Spotlight"
            )
        case .missionControl: return SystemActionFace(
                systemImage: "rectangle.3.group",
                spoken: "Mission Control",
                frameName: "Mission Control"
            )
        case .spaceLeft: return SystemActionFace(
                systemImage: "arrow.left.square",
                spoken: "Previous Space",
                frameName: "Previous Space"
            )
        case .spaceRight: return SystemActionFace(
                systemImage: "arrow.right.square",
                spoken: "Next Space",
                frameName: "Next Space"
            )
        case .appSwitcher: return SystemActionFace(
                systemImage: "square.on.square",
                spoken: "App Switcher",
                frameName: "App Switcher"
            )
        case .appExpose: return SystemActionFace(
                systemImage: "rectangle.on.rectangle",
                spoken: "App Exposé",
                frameName: "App Exposé"
            )
        case .showDesktop: return SystemActionFace(
                systemImage: "macwindow.on.rectangle",
                spoken: "Show Desktop",
                frameName: "Show Desktop"
            )
        case .showApps: return SystemActionFace(systemImage: "square.grid.3x3", spoken: "Apps", frameName: "Apps")
        case .brightnessDown, .brightnessUp, .mediaPrevious, .mediaPlayPause,
             .mediaNext, .volumeMute, .volumeDown, .volumeUp:
            preconditionFailure("Unhandled media system action \(action)")
        }
    }

    private static func mediaActionNames(_ action: SystemAction) -> SystemActionFace? {
        switch action {
        case .brightnessDown: SystemActionFace(
                systemImage: "sun.min",
                spoken: "Brightness Down",
                frameName: "Brightness Down"
            )
        case .brightnessUp: SystemActionFace(
                systemImage: "sun.max",
                spoken: "Brightness Up",
                frameName: "Brightness Up"
            )
        case .mediaPrevious: SystemActionFace(
                systemImage: "backward.fill",
                spoken: "Previous Track",
                frameName: "Previous Track"
            )
        case .mediaPlayPause: SystemActionFace(
                systemImage: "playpause.fill",
                spoken: "Play or Pause",
                frameName: "Play or Pause"
            )
        case .mediaNext: SystemActionFace(systemImage: "forward.fill", spoken: "Next Track", frameName: "Next Track")
        case .volumeMute: SystemActionFace(systemImage: "speaker.slash.fill", spoken: "Mute", frameName: "Mute")
        case .volumeDown: SystemActionFace(
                systemImage: "speaker.wave.1.fill",
                spoken: "Volume Down",
                frameName: "Volume Down"
            )
        case .volumeUp: SystemActionFace(
                systemImage: "speaker.wave.3.fill",
                spoken: "Volume Up",
                frameName: "Volume Up"
            )
        case .spotlight, .missionControl, .spaceLeft, .spaceRight,
             .appSwitcher, .appExpose, .showDesktop, .showApps:
            nil
        }
    }

    private static func pageNames(_ page: MacKeyboardView.Page) -> (face: String, spoken: LocalizedStringResource) {
        switch page {
        case .letters: ("ABC", "Letters")
        case .symbols: ("123", "Numbers and Symbols")
        case .shiftedSymbols: ("#+=", "More Symbols")
        }
    }
}

struct MacKeyboardKeyCapLabel: View {
    let face: MacKeyboardKeyFace
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            if let systemImage = face.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: min(17, height * 0.42), weight: .medium))
                if !face.text.isEmpty {
                    Text(face.text)
                        .font(.system(size: min(11, height * 0.28), weight: .medium))
                }
            } else {
                Text(face.text)
                    .font(.system(size: textSize, weight: face.isSpecial ? .medium : .regular))
            }
            if let caption = face.caption, width >= 44 {
                Text(caption)
                    .font(.system(size: min(10, height * 0.26), weight: .medium))
                    .opacity(0.75)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: width, height: height)
        .contentShape(.rect)
    }

    private var textSize: CGFloat {
        let isCharacter = face.text.count == 1 && !face.isSpecial
        return isCharacter ? min(22, height * 0.5) : min(15, height * 0.38)
    }
}

struct MacKeyboardKeyCapButtonStyle: ButtonStyle {
    let isSpecial: Bool
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color.white : palette.textPrimary.color)
            .background(
                Self.fill(isSpecial: isSpecial, isActive: isActive, isPressed: configuration.isPressed),
                in: .rect(cornerRadius: 7, style: .continuous)
            )
            .shadow(color: DeckPalette.keyShadow.color, radius: 0, x: 0, y: 1)
    }

    static func fill(isSpecial: Bool, isActive: Bool, isPressed: Bool) -> Color {
        if isActive {
            return KitTint.blue.color
        }
        return isSpecial != isPressed ? DeckPalette.specialKey.color : DeckPalette.key.color
    }
}

struct HoldableKeyboardKeyView<Overlay: View>: View {
    let face: MacKeyboardKeyFace
    let width: CGFloat
    let height: CGFloat
    let isActive: Bool
    let spokenLabel: LocalizedStringResource
    let accessibilityValue: LocalizedStringResource
    let accessibilityHint: LocalizedStringResource?
    let holdActionTitle: LocalizedStringResource
    let frameReporter: Overlay
    let onTouchDown: () -> Void
    let onTouchUp: (Bool) -> Void
    let onCancel: () -> Void
    let onAccessibleTap: () -> Void
    let onAccessibleHold: () -> Void

    @GestureState private var isGestureActive = false
    @State private var didCompleteGesture = false

    var body: some View {
        MacKeyboardKeyCapLabel(face: face, width: width, height: height)
            .foregroundStyle(isActive ? Color.white : palette.textPrimary.color)
            .background(
                MacKeyboardKeyCapButtonStyle.fill(
                    isSpecial: face.isSpecial,
                    isActive: isActive,
                    isPressed: isGestureActive
                ),
                in: .rect(cornerRadius: 7, style: .continuous)
            )
            .shadow(color: DeckPalette.keyShadow.color, radius: 0, x: 0, y: 1)
            .background(frameReporter)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onEnded { value in
                        didCompleteGesture = true
                        let hitBounds = CGRect(origin: .zero, size: CGSize(width: width, height: height))
                            .insetBy(dx: -12, dy: -12)
                        onTouchUp(hitBounds.contains(value.location))
                    }
            )
            .onChange(of: isGestureActive) { _, active in
                if active {
                    didCompleteGesture = false
                    onTouchDown()
                } else if !didCompleteGesture {
                    onCancel()
                }
            }
            .onDisappear {
                onCancel()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(Text(spokenLabel))
            .accessibilityValue(Text(accessibilityValue))
            .accessibilityHint(accessibilityHint.map { Text($0) } ?? Text(""))
            .accessibilityAction {
                onAccessibleTap()
            }
            .accessibilityAction(named: Text(holdActionTitle)) {
                onAccessibleHold()
            }
    }
}
