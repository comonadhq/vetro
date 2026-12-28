import SwiftUI

private let palette = KitPalette.standard

enum ToolFanGeometry {
    static let bladeSize = CGSize(width: 244, height: 46)
    static let symbolInset: CGFloat = 14
    static let symbolWidth: CGFloat = 24
    static let nameGap: CGFloat = 6
    static let nameWidth: CGFloat = 78
    static let bladeOverlap: CGFloat = 20
    static let highestDegrees: Double = 85

    static func angle(at index: Int, of count: Int, isLeftHanded: Bool = false) -> Angle {
        .degrees((isLeftHanded ? -1 : 1) * Double(index) * highestDegrees / Double(max(1, count - 1)))
    }

    static var reach: CGFloat {
        let steepest = Angle.degrees(highestDegrees).radians
        return bladeSize.width * sin(steepest) + bladeSize.height / 2 * cos(steepest)
    }

    static func frame(around button: CGPoint, isLeftHanded: Bool) -> CGRect {
        let halfBlade = bladeSize.height / 2
        let pivot = FoldGeometryAdapter.toolButtonSize / 2 - bladeOverlap
        let (far, near) = (bladeSize.width - pivot, pivot + halfBlade)
        return CGRect(
            x: button.x - (isLeftHanded ? near : far),
            y: button.y - reach,
            width: far + near,
            height: reach + halfBlade
        )
    }
}

extension ScreenTool {
    var function: VetroFunction? {
        if case let .function(function) = content { function } else { nil }
    }

    var title: LocalizedStringResource {
        switch content {
        case let .function(function): function.title
        case let .page(title, _, _): title
        }
    }

    var hint: LocalizedStringResource {
        switch content {
        case let .function(function): function.sentence
        case let .page(_, hint, _): hint
        }
    }

    var systemImage: String {
        switch content {
        case let .function(function): function.glyph.systemImage
        case let .page(_, _, systemImage): systemImage
        }
    }

    private enum Content {
        case function(VetroFunction)
        case page(title: LocalizedStringResource, hint: LocalizedStringResource, systemImage: String)
    }

    private var content: Content {
        switch self {
        case .pointer: .function(.pointer)
        case .touch: .function(.touch)
        case .split: .function(.splitView)
        case .keyboard: .function(.keyboard)
        case .commands: .function(.commands)
        case .windows:
            .page(
                title: "Windows",
                hint: "Arranges the Mac windows and selects a display.",
                systemImage: "macwindow.on.rectangle"
            )
        case .mac:
            .page(
                title: "This Mac",
                hint: "Opens sound, files, power and care.",
                systemImage: "desktopcomputer"
            )
        }
    }

    var tone: KitRGB {
        switch self {
        case .pointer: KitRGB(hex: 0x3A3F4B)
        case .touch: KitRGB(hex: 0x1F5C99)
        case .split: KitRGB(hex: 0x6B5B3E)
        case .keyboard: KitRGB(hex: 0x4F5663)
        case .commands: KitRGB(hex: 0x7A3E2B)
        case .windows: KitRGB(hex: 0x2F5D50)
        case .mac: KitRGB(hex: 0x5B2E5F)
        }
    }
}

struct ToolFanView: View {
    let setup: ScreenSetup
    let isOverPicture: Bool
    let facts: FunctionFacts
    let blockedReason: LocalizedStringResource?
    let fanFits: Bool
    let listFrame: CGRect
    var isLeftHanded = false
    @Binding var isOpen: Bool
    let onSelect: (ScreenTool) -> Void

    @Environment(\.vetroOptics) private var optics
    private var reduceMotion: Bool { optics.motion != .full }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @ScaledMetric(relativeTo: .body) private var listTextWidth: CGFloat = 160
    @State private var isResting = false

    private static let restDelay: Duration = .seconds(3)
    private static let narrowestList: CGFloat = 240

    private let tools = ScreenTool.allCases

    private var nearSide: Alignment {
        isLeftHanded ? .leading : .trailing
    }

    private var anchor: UnitPoint {
        isLeftHanded ? .leading : .trailing
    }

    var displays: DisplayShortcuts?

    private var showsList: Bool {
        if dynamicTypeSize.isAccessibilitySize || isVoiceOverOn || !fanFits { return true }
        guard let displays else { return false }
        return dynamicTypeSize > .xLarge || displays.choices.count > 3
            || listFrame.width < CGFloat(displays.choices.count) * 112
            || listFrame.minY > -ToolFanGeometry.reach - 88
    }

    @ViewBuilder
    private var displayBar: some View {
        if let displays {
            displays
                .frame(width: min(380, listFrame.width))
                .background(palette.card.color, in: .rect(cornerRadius: 17))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
                .offset(y: -ToolFanGeometry.reach - 46)
                .transition(.opacity)
        }
    }

    var body: some View {
        ZStack(alignment: nearSide) {
            if isOpen {
                if showsList {
                    list
                } else {
                    displayBar
                    ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                        let angle = ToolFanGeometry.angle(at: index, of: tools.count, isLeftHanded: isLeftHanded)
                        blade(tool)
                            .rotationEffect(angle, anchor: anchor)
                            .offset(x: isLeftHanded ? ToolFanGeometry.bladeOverlap : -ToolFanGeometry.bladeOverlap)
                            .transition(
                                reduceMotion ? .opacity : .modifier(
                                    active: FoldedBlade(angle: angle, anchor: anchor),
                                    identity: FoldedBlade(angle: nil, anchor: anchor)
                                )
                                .animation(animation(at: index))
                            )
                    }
                }
            }
            button
        }
        .frame(
            width: FoldGeometryAdapter.toolButtonSize,
            height: FoldGeometryAdapter.toolButtonSize,
            alignment: nearSide
        )
        .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
        .task(id: isOpen) {
            isResting = false
            guard !isOpen else {
                return
            }
            try? await Task.sleep(for: Self.restDelay)
            guard !Task.isCancelled else {
                return
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) {
                isResting = true
            }
        }
    }

    private var button: some View {
        Button {
            toggle()
        } label: {
            VetroMark()
                .frame(width: 24, height: 24)
                .frame(
                    width: FoldGeometryAdapter.toolButtonSize,
                    height: FoldGeometryAdapter.toolButtonSize
                )
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background {
            if !optics.glass {
                Circle().fill(palette.barButton.color)
                    .overlay(Circle().strokeBorder(palette.textBarGlyph.color, lineWidth: 1))
            }
        }
        .glassEffect(optics.glass ? .regular.tint(palette.barButton.color).interactive() : .identity, in: .circle)
        .overlay(alignment: .topTrailing) {
            if blockedReason != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, KitTint.caution.color)
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityHidden(true)
            }
        }
        .opacity(isResting && optics.glass && blockedReason == nil && isOverPicture ? 0.45 : 1)
        .accessibilityLabel("Vetro Controls")
        .accessibilityInputLabels(["Vetro Controls", "V"])
        .accessibilityValue(Text(blockedReason ?? (setup.model == .pointer ? "Pointer" : "Touch")))
        .accessibilityHint(isOpen ? "Closes the controls" : "Changes how you control the Mac")
        .accessibilityIdentifier("workspace.toolButton")
    }

    private func blade(_ tool: ScreenTool) -> some View {
        let isActive = setup.isActive(tool)
        let block = tool.function?.block(facts)
        return Button {
            select(tool)
        } label: {
            HStack(spacing: ToolFanGeometry.nameGap) {
                if isLeftHanded {
                    Spacer(minLength: 0)
                }
                Image(systemName: tool.systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: ToolFanGeometry.symbolWidth)
                Text(tool.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: ToolFanGeometry.nameWidth, alignment: .leading)
                if !isLeftHanded {
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(.white.opacity(block == nil ? 1 : 0.6))
            .padding(isLeftHanded ? .trailing : .leading, ToolFanGeometry.symbolInset)
            .frame(width: ToolFanGeometry.bladeSize.width, height: ToolFanGeometry.bladeSize.height)
            .background(tool.tone.color, in: bladeShape)
            .overlay {
                bladeShape.strokeBorder(.white.opacity(isActive ? 0.95 : 0.14), lineWidth: isActive ? 2.5 : 1)
            }
            .overlay {
                if isActive { VetroOpticalEdge(outline: bladeShape.inset(by: 4)) }
            }
            .contentShape(bladeShape)
        }
        .buttonStyle(ToolBladeButtonStyle(anchor: anchor))
        .disabled(block != nil)
        .home(ofTool: tool, shape: bladeShape, tint: .white)
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .accessibilityLabel(Text(tool.title))
        .accessibilityHint(hint(of: tool, blockedBy: block))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
    }

    private var bladeShape: UnevenRoundedRectangle {
        let (leading, trailing): (CGFloat, CGFloat) = isLeftHanded ? (23, 12) : (12, 23)
        return UnevenRoundedRectangle(
            topLeadingRadius: leading,
            bottomLeadingRadius: leading,
            bottomTrailingRadius: trailing,
            topTrailingRadius: trailing,
            style: .continuous
        )
    }

    private var list: some View {
        ViewThatFits(in: .vertical) {
            listRows
            ScrollView {
                listRows
            }
            .scrollIndicatorsFlash(onAppear: true)
        }
        .frame(width: min(listFrame.width, max(Self.narrowestList, listTextWidth)))
        .background(palette.card.color)
        .clipShape(.rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
        .frame(
            width: listFrame.width,
            height: listFrame.height,
            alignment: isLeftHanded ? .bottomLeading : .bottomTrailing
        )
        .offset(
            x: isLeftHanded
                ? listFrame.minX + FoldGeometryAdapter.toolButtonSize / 2
                : listFrame.maxX - FoldGeometryAdapter.toolButtonSize / 2,
            y: listFrame.midY
        )
    }

    private var listRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let displays {
                DisplayShortcuts(
                    choices: displays.choices, isEnabled: displays.isEnabled, select: displays.select, asList: true
                )
                Divider()
            }
            ForEach(tools) { tool in
                let block = tool.function?.block(facts)
                Button {
                    select(tool)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tool.systemImage)
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .frame(width: 44)
                        Text(tool.title)
                        Spacer(minLength: 0)
                        if setup.isActive(tool) {
                            Image(systemName: "checkmark")
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .foregroundStyle(palette.textAction.color)
                                .accessibilityHidden(true)
                        }
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(block == nil ? palette.textPrimary.color : palette.textSecondary.color)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(block != nil)
                .accessibilityLabel(Text(tool.title))
                .accessibilityHint(hint(of: tool, blockedBy: block))
                .accessibilityAddTraits(setup.isActive(tool) ? [.isSelected] : [])
                .accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
                .home(ofTool: tool, shape: .rect(cornerRadius: 12), tint: KitTint.blue.color)
            }
        }
        .padding(.vertical, 8)
    }

    private func hint(of tool: ScreenTool, blockedBy block: FunctionBlock?) -> Text {
        block.map { Text(verbatim: $0.text) } ?? Text(tool.hint)
    }

    private func animation(at index: Int) -> Animation {
        guard !reduceMotion else {
            return .easeOut(duration: 0.12)
        }
        let order = isOpen ? index : tools.count - 1 - index
        return .spring(duration: 0.34, bounce: 0.24).delay(Double(order) * 0.018)
    }

    private func toggle() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.2)) {
            isOpen.toggle()
        }
    }

    private func select(_ tool: ScreenTool) {
        toggle()
        onSelect(tool)
    }
}

private struct FoldedBlade: ViewModifier {
    let angle: Angle?
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .rotationEffect(-(angle ?? .zero), anchor: anchor)
            .scaleEffect(angle == nil ? 1 : 0.2, anchor: anchor)
            .opacity(angle == nil ? 1 : 0)
    }
}

private struct ToolBladeButtonStyle: ButtonStyle {
    let anchor: UnitPoint

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.12 : 0)
            .scaleEffect(configuration.isPressed ? 1.03 : 1, anchor: anchor)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
