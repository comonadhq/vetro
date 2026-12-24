import SwiftUI

private let palette = KitPalette.standard

enum ToolFanGeometry {
    static let bladeSize = CGSize(width: 244, height: 46)
    static let nameWidth: CGFloat = 92
    static let bladeOverlap: CGFloat = 20
    static let highestDegrees: Double = 85

    static func angle(at index: Int, of count: Int) -> Angle {
        .degrees(Double(index) * highestDegrees / Double(max(1, count - 1)))
    }

    static func reach(for tools: [ScreenTool]) -> CGFloat {
        let steepest = angle(at: tools.count - 1, of: tools.count).radians
        return bladeSize.width * sin(steepest) + bladeSize.height / 2 * cos(steepest)
    }
}

extension ScreenTool {
    static func offered(canSplit: Bool) -> [Self] {
        allCases.filter { $0 != .split || canSplit }
    }

    var title: LocalizedStringResource {
        switch self {
        case .pointer: "Pointer"
        case .touch: "Touch"
        case .split: "Split View"
        case .keyboard: "Keyboard"
        case .commands: "Commands"
        case .windows: "Windows"
        case .mac: "This Mac"
        }
    }

    var hint: LocalizedStringResource {
        switch self {
        case .pointer: "Your finger moves the Mac pointer."
        case .touch: "Your finger touches the Mac screen."
        case .split: "Shows the Mac above and the controls below."
        case .keyboard: "Shows or hides the Mac keyboard."
        case .commands: "Finds and runs a menu command of the Mac app."
        case .windows: "Selects a window, a display or the Mac text size."
        case .mac: "Opens sound, files, power and care."
        }
    }

    var systemImage: String {
        switch self {
        case .pointer: "cursorarrow"
        case .touch: "hand.point.up.left.fill"
        case .split: "rectangle.split.1x2.fill"
        case .keyboard: "keyboard.fill"
        case .commands: "command"
        case .windows: "macwindow.on.rectangle"
        case .mac: "desktopcomputer"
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
    let canSplit: Bool
    let blockedReason: LocalizedStringResource?
    let fanFits: Bool
    let listFrame: CGRect
    @Binding var isOpen: Bool
    let onSelect: (ScreenTool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @ScaledMetric(relativeTo: .body) private var listTextWidth: CGFloat = 160
    @State private var isResting = false

    private static let restDelay: Duration = .seconds(3)
    private static let narrowestList: CGFloat = 240

    private var tools: [ScreenTool] {
        ScreenTool.offered(canSplit: canSplit)
    }

    private var showsList: Bool {
        dynamicTypeSize.isAccessibilitySize || isVoiceOverOn || !fanFits
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if isOpen {
                if showsList {
                    list
                } else {
                    ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                        let angle = ToolFanGeometry.angle(at: index, of: tools.count)
                        blade(tool)
                            .rotationEffect(angle, anchor: .trailing)
                            .offset(x: -ToolFanGeometry.bladeOverlap)
                            .transition(
                                .modifier(active: FoldedBlade(angle: angle), identity: FoldedBlade(angle: nil))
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
            alignment: .trailing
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
            withAnimation(.easeOut(duration: 0.6)) {
                isResting = true
            }
        }
    }

    private var button: some View {
        Button {
            toggle()
        } label: {
            Image("VetroMarkLight")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(
                    width: FoldGeometryAdapter.toolButtonSize,
                    height: FoldGeometryAdapter.toolButtonSize
                )
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .overlay(alignment: .topTrailing) {
            if blockedReason != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, KitTint.orange.color)
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityHidden(true)
            }
        }
        .opacity(isResting && blockedReason == nil && isOverPicture ? 0.45 : 1)
        .accessibilityLabel("Vetro Controls")
        .accessibilityInputLabels(["Vetro Controls", "V"])
        .accessibilityValue(Text(blockedReason ?? (setup.model == .pointer ? "Pointer" : "Touch")))
        .accessibilityHint(isOpen ? "Closes the controls" : "Changes how you control the Mac")
        .accessibilityIdentifier("workspace.toolButton")
    }

    private func blade(_ tool: ScreenTool) -> some View {
        let isActive = setup.isActive(tool)
        return Button {
            select(tool)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tool.systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 24)
                Text(tool.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: ToolFanGeometry.nameWidth, alignment: .leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.leading, 14)
            .frame(width: ToolFanGeometry.bladeSize.width, height: ToolFanGeometry.bladeSize.height)
            .background(tool.tone.color, in: bladeShape)
            .overlay {
                bladeShape.strokeBorder(.white.opacity(isActive ? 0.95 : 0.14), lineWidth: isActive ? 2.5 : 1)
            }
            .contentShape(bladeShape)
        }
        .buttonStyle(ToolBladeButtonStyle())
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .accessibilityLabel(Text(tool.title))
        .accessibilityHint(Text(tool.hint))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
    }

    private var bladeShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 12,
            bottomLeadingRadius: 12,
            bottomTrailingRadius: 23,
            topTrailingRadius: 23,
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
        .frame(width: listFrame.width, height: listFrame.height, alignment: .bottomTrailing)
        .offset(x: listFrame.maxX - FoldGeometryAdapter.toolButtonSize / 2, y: listFrame.midY)
    }

    private var listRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(tools) { tool in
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
                    .foregroundStyle(palette.textPrimary.color)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tool.title))
                .accessibilityHint(Text(tool.hint))
                .accessibilityAddTraits(setup.isActive(tool) ? [.isSelected] : [])
                .accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
            }
        }
        .padding(.vertical, 8)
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

    func body(content: Content) -> some View {
        content
            .rotationEffect(-(angle ?? .zero), anchor: .trailing)
            .scaleEffect(angle == nil ? 1 : 0.2, anchor: .trailing)
            .opacity(angle == nil ? 1 : 0)
    }
}

private struct ToolBladeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.12 : 0)
            .scaleEffect(configuration.isPressed ? 1.03 : 1, anchor: .trailing)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
