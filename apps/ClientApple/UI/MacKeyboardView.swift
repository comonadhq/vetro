import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct MacKeyboardKeyFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

struct MacKeyboardView: View {
    static let coordinateSpaceName = "MacKeyboardView"
    static let functionRowStorageKey = "workspace.keyboard.functionRow"

    let store: WorkspaceStore
    @State private var page: Page = .letters
    @AppStorage(MacKeyboardView.functionRowStorageKey) private var functionRow: FunctionRow = .systemActions

    var body: some View {
        GeometryReader { proxy in
            let metrics = KeyboardMetrics(size: proxy.size)
            let rows = Self.layout(page: page, functionRow: functionRow, width: metrics.widthClass)
            let panel = RoundedRectangle(cornerRadius: DeckMetrics.panelRadius, style: .continuous)
            Group {
                if metrics.needsVerticalScroll {
                    ScrollView(.vertical, showsIndicators: false) {
                        keyboardRows(rows, metrics: metrics)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .background(DeckPalette.keyboardPanel.color, in: panel)
                    .clipShape(panel)
                } else {
                    keyboardRows(rows, metrics: metrics)
                        .background(DeckPalette.keyboardPanel.color, in: panel)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .coordinateSpace(name: Self.coordinateSpaceName)
        }
    }

    private func keyboardRows(_ rows: [Row], metrics: KeyboardMetrics) -> some View {
        VStack(spacing: metrics.rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                keyRow(row, metrics: metrics, height: index == 0 ? metrics.functionRowHeight : metrics.keyHeight)
            }
        }
        .padding(metrics.padding)
    }

    private func keyRow(_ row: Row, metrics: KeyboardMetrics, height: CGFloat) -> some View {
        HStack(spacing: metrics.keySpacing) {
            ForEach(Array(zip(row.keys, metrics.widths(for: row))), id: \.0.id) { key, width in
                keyButton(key, widthClass: metrics.widthClass, width: width, height: height)
            }
        }
        .frame(width: metrics.keyboardWidth)
    }

    private func keyButton(_ key: Key, widthClass: WidthClass, width: CGFloat, height: CGFloat) -> some View {
        let face = KeyFace(role: key.role)
        let isActive = isActive(key.role)
        return Button {
            press(key.role, widthClass: widthClass)
        } label: {
            KeyCapLabel(face: face, width: width, height: height)
        }
        .buttonStyle(KeyCapButtonStyle(isSpecial: face.isSpecial, isActive: isActive))
        .background(keyFrameReporter(for: face.frameName))
        .accessibilityLabel(face.spokenName)
        .accessibilityValue(accessibilityValue(for: key.role))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func accessibilityValue(for role: Role) -> String {
        role == .functionRowToggle ? functionRow.accessibilityTitle : ""
    }

    private func isActive(_ role: Role) -> Bool {
        switch role {
        case let .modifier(key):
            store.keyboardForwarder.onScreenModifiers.contains(key.modifier)
        case .functionRowToggle:
            functionRow != .systemActions
        case .type, .system, .page:
            false
        }
    }

    private func press(_ role: Role, widthClass: WidthClass) {
        switch role {
        case let .type(cap):
            Task { await store.tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers) }
        case let .modifier(key):
            store.toggleOnScreenModifier(key.modifier)
        case let .system(action):
            Task { await store.triggerSystemAction(action) }
        case let .page(target):
            page = target
            store.keyboardForwarder.limitOnScreenModifiers(
                to: Self.shownModifiers(page: target, functionRow: functionRow, width: widthClass)
            )
        case .functionRowToggle:
            functionRow = functionRow.toggled
        }
    }

    private func keyFrameReporter(for name: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: MacKeyboardKeyFramesKey.self,
                value: [name: proxy.frame(in: .named(Self.coordinateSpaceName))]
            )
        }
    }
}

private struct KeyboardMetrics {
    private static let minimumKeyHeight: CGFloat = 24
    private static let functionRowScale: CGFloat = 0.8

    let widthClass: MacKeyboardView.WidthClass
    let padding: CGFloat
    let rowSpacing: CGFloat
    let keySpacing: CGFloat
    let unit: CGFloat
    let keyboardWidth: CGFloat
    let keyHeight: CGFloat
    let functionRowHeight: CGFloat
    let needsVerticalScroll: Bool

    init(size: CGSize) {
        let width = size.width > 0 ? size.width : 320
        let height = size.height > 0 ? size.height : 320
        widthClass = MacKeyboardView.WidthClass(width: width)
        let isWide = widthClass == .wide
        switch widthClass {
        case .narrow:
            padding = 3
            rowSpacing = 4
            keySpacing = 2
        case .compact:
            padding = 4
            rowSpacing = 6
            keySpacing = 4
        case .wide:
            padding = 10
            rowSpacing = 8
            keySpacing = 6
        }
        let innerWidth = max(1, width - padding * 2)
        let rows = MacKeyboardView.layout(page: .letters, functionRow: .systemActions, width: widthClass)
        let unitRows = rows.filter { $0.sizing == .units }
        let spacing = keySpacing
        let fittedUnit = unitRows
            .map { (innerWidth - Self.gaps(in: $0, spacing: spacing)) / Self.span(of: $0) }
            .min() ?? innerWidth / 10
        let resolvedUnit = min(isWide ? 64 : 48, fittedUnit)
        unit = resolvedUnit
        keyboardWidth = min(
            innerWidth,
            unitRows.map { Self.span(of: $0) * resolvedUnit + Self.gaps(in: $0, spacing: spacing) }.max() ?? innerWidth
        )
        let available = height - padding * 2 - rowSpacing * CGFloat(rows.count - 1)
        let fittedHeight = floor(available / (CGFloat(rows.count - 1) + Self.functionRowScale))
        keyHeight = min(isWide ? 56 : 46, max(Self.minimumKeyHeight, fittedHeight))
        functionRowHeight = floor(keyHeight * Self.functionRowScale)
        needsVerticalScroll = fittedHeight < Self.minimumKeyHeight
    }

    func widths(for row: MacKeyboardView.Row) -> [CGFloat] {
        switch row.sizing {
        case .units:
            return row.keys.map { $0.span * unit }
        case .weights:
            let free = keyboardWidth - Self.gaps(in: row, spacing: keySpacing)
            let total = Self.span(of: row)
            return row.keys.map { free * $0.span / total }
        }
    }

    private static func span(of row: MacKeyboardView.Row) -> CGFloat {
        row.keys.reduce(0) { $0 + $1.span }
    }

    private static func gaps(in row: MacKeyboardView.Row, spacing: CGFloat) -> CGFloat {
        spacing * CGFloat(max(0, row.keys.count - 1))
    }
}

private struct KeyFace {
    let text: String
    let systemImage: String?
    let caption: String?
    let isSpecial: Bool
    let spokenName: String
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
            spokenName = named?.spoken ?? cap.label
            frameName = cap.label
        case let .modifier(key):
            let word = Self.modifierWord(key.modifier)
            text = ""
            systemImage = word
            caption = word
            isSpecial = true
            spokenName = word.capitalized
            frameName = word
        case let .system(action):
            let names = Self.systemActionNames(action)
            text = ""
            systemImage = names.systemImage
            caption = nil
            isSpecial = true
            spokenName = names.spoken
            frameName = names.spoken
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
        let spoken: String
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

    private static func modifierWord(_ modifier: KeyModifiers) -> String {
        if modifier == .control {
            "control"
        } else if modifier == .option {
            "option"
        } else if modifier == .command {
            "command"
        } else {
            "shift"
        }
    }

    private static func systemActionNames(_ action: SystemAction) -> (systemImage: String, spoken: String) {
        if let media = mediaActionNames(action) {
            return media
        }
        switch action {
        case .spotlight: return ("magnifyingglass", "Spotlight")
        case .missionControl: return ("rectangle.3.group", "Mission Control")
        case .spaceLeft: return ("arrow.left.square", "Previous Space")
        case .spaceRight: return ("arrow.right.square", "Next Space")
        case .appSwitcher: return ("square.on.square", "App Switcher")
        case .appExpose: return ("rectangle.on.rectangle", "App Exposé")
        case .showDesktop: return ("macwindow.on.rectangle", "Show Desktop")
        case .showApps: return ("square.grid.3x3", "Apps")
        case .brightnessDown, .brightnessUp, .mediaPrevious, .mediaPlayPause,
             .mediaNext, .volumeMute, .volumeDown, .volumeUp:
            preconditionFailure("Unhandled media system action \(action)")
        }
    }

    private static func mediaActionNames(_ action: SystemAction) -> (systemImage: String, spoken: String)? {
        switch action {
        case .brightnessDown: ("sun.min", "Brightness Down")
        case .brightnessUp: ("sun.max", "Brightness Up")
        case .mediaPrevious: ("backward.fill", "Previous Track")
        case .mediaPlayPause: ("playpause.fill", "Play or Pause")
        case .mediaNext: ("forward.fill", "Next Track")
        case .volumeMute: ("speaker.slash.fill", "Mute")
        case .volumeDown: ("speaker.wave.1.fill", "Volume Down")
        case .volumeUp: ("speaker.wave.3.fill", "Volume Up")
        case .spotlight, .missionControl, .spaceLeft, .spaceRight,
             .appSwitcher, .appExpose, .showDesktop, .showApps:
            nil
        }
    }

    private static func pageNames(_ page: MacKeyboardView.Page) -> (face: String, spoken: String) {
        switch page {
        case .letters: ("ABC", "Letters")
        case .symbols: ("123", "Numbers and Symbols")
        case .shiftedSymbols: ("#+=", "More Symbols")
        }
    }
}

private struct KeyCapLabel: View {
    let face: KeyFace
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

private struct KeyCapButtonStyle: ButtonStyle {
    let isSpecial: Bool
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color.white : palette.textPrimary.color)
            .background(fill(isPressed: configuration.isPressed), in: .rect(cornerRadius: 7, style: .continuous))
            .shadow(color: DeckPalette.keyShadow.color, radius: 0, x: 0, y: 1)
    }

    private func fill(isPressed: Bool) -> Color {
        if isActive {
            return KitTint.blue.color
        }
        return isSpecial != isPressed ? DeckPalette.specialKey.color : DeckPalette.key.color
    }
}
