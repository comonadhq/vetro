import SwiftUI

private let palette = KitPalette.standard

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
}

enum SessionToolGroup {
    static let input: [ScreenTool] = [.pointer, .touch]
    static let layout: [ScreenTool] = [.split, .keyboard]
    static let pages: [ScreenTool] = [.commands, .windows, .mac]
}

extension FunctionFacts {
    func isSelected(_ tool: ScreenTool, in setup: ScreenSetup) -> Bool {
        setup.isActive(tool) && (tool != .split || canSplit)
    }
}

struct ToolFanView: View {
    let setup: ScreenSetup
    let isOverPicture: Bool
    let facts: FunctionFacts
    let blockedReason: LocalizedStringResource?
    let listFrame: CGRect
    var isLeftHanded = false
    @Binding var isOpen: Bool
    let onSelect: (ScreenTool) -> Void

    @Environment(\.vetroOptics) private var optics
    private var reduceMotion: Bool { optics.motion != .full }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var preferredWidth: CGFloat = 314
    @State private var isResting = false
    private static let restDelay: Duration = .seconds(3)

    var displays: DisplayShortcuts?
    var keyboardChoice: KeyboardChoice?

    private var width: CGFloat {
        min(listFrame.width, max(288, preferredWidth))
    }

    private var stacksRows: Bool {
        dynamicTypeSize > .xLarge || width < 268
    }

    var body: some View {
        button
            .overlay {
                if isOpen {
                    panel
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(isOpen ? .isModal : [])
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
                withAnimation(KitMotion.settle.animation(reduceMotion: reduceMotion)) {
                    isResting = true
                }
            }
    }

    private var button: some View {
        Button {
            toggle()
        } label: {
            Group {
                if isOpen {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.textBarGlyph.color)
                } else {
                    VetroMark()
                }
            }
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
            if blockedReason != nil, !isOpen {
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

    private var panel: some View {
        let beside = listFrame.maxY > 0
        let alignment: Alignment = beside ? .center : .bottom
        let x = isLeftHanded ? listFrame.minX + width / 2 : listFrame.maxX - width / 2
        return ViewThatFits(in: .vertical) {
            rows.fixedSize(horizontal: false, vertical: true)
            ScrollView { rows }
                .scrollIndicatorsFlash(onAppear: true)
        }
        .frame(width: width)
        .background(palette.card.color)
        .clipShape(.rect(cornerRadius: KitRadius.panel, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: KitRadius.panel).strokeBorder(.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .frame(height: listFrame.height, alignment: alignment)
        .offset(x: x, y: listFrame.midY)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, toggle)
    }

    private var rows: some View {
        VStack(spacing: 6) {
            if let displays {
                DisplayShortcuts(
                    choices: displays.choices,
                    isEnabled: displays.isEnabled,
                    select: displays.select,
                    asList: stacksRows || displays.choices.count > 2
                )
                Divider()
            }
            pair(SessionToolGroup.input)
            pair(SessionToolGroup.layout)
            if let keyboardChoice {
                Button(action: keyboardChoice.perform) {
                    row(
                        keyboardChoice.target.title(isPad: keyboardChoice.isPad),
                        symbol: keyboardChoice.target.symbol,
                        accessory: "arrow.left.arrow.right"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workspace.deviceKeyboard")
            }
            Divider()
            VStack(spacing: 0) {
                ForEach(SessionToolGroup.pages) { tool in
                    toolButton(tool, opensPage: true)
                }
            }
        }
        .padding(10)
    }

    private func pair(_ tools: [ScreenTool]) -> some View {
        let layout = stacksRows ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(tools) { tool in
                toolButton(tool, opensPage: false)
            }
        }
    }

    private func toolButton(_ tool: ScreenTool, opensPage: Bool) -> some View {
        let active = facts.isSelected(tool, in: setup)
        let block = tool.function?.block(facts)
        let title = if tool == .keyboard, !setup.isKeyboardShown, let keyboardChoice {
            setup.keyboard.title(isPad: keyboardChoice.isPad)
        } else {
            tool.title
        }
        return Button {
            toggle()
            onSelect(tool)
        } label: {
            if opensPage {
                row(title, symbol: tool.systemImage, accessory: "chevron.forward")
            } else {
                let ink = active ? palette.textAction.color : palette.textPrimary.color
                Group {
                    if stacksRows {
                        stackedLabel(title, symbol: tool.systemImage, accessory: active ? "checkmark" : nil)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: tool.systemImage).frame(width: 21)
                            Text(title).fixedSize(horizontal: false, vertical: true)
                            if active {
                                Image(systemName: "checkmark").font(.caption.weight(.bold))
                            }
                        }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(block == nil ? ink : palette.textSecondary.color)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(ink.opacity(active ? 0.13 : 0.055), in: .rect(cornerRadius: KitRadius.inner))
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .disabled(block != nil)
        .accessibilityLabel(Text(title))
        .accessibilityHint(block.map { Text(verbatim: $0.text) } ?? Text(tool.hint))
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
        .home(ofTool: tool, shape: .rect(cornerRadius: KitRadius.inner), tint: KitTint.blue.color)
    }

    private func stackedLabel(_ title: LocalizedStringResource, symbol: String, accessory: String?) -> some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 26)
                    Text(title).fixedSize()
                }
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let accessory {
                Image(systemName: accessory)
                    .font(.system(size: 17, weight: .semibold))
            }
        }
        .multilineTextAlignment(.leading)
        .font(.subheadline.weight(.semibold))
    }

    private func row(_ title: LocalizedStringResource, symbol: String, accessory: String) -> some View {
        Group {
            if stacksRows {
                stackedLabel(title, symbol: symbol, accessory: accessory)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .foregroundStyle(palette.textAction.color)
                        .frame(width: 26)
                    Text(title)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: accessory)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                        .accessibilityHidden(true)
                }
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(palette.textPrimary.color)
        .padding(.horizontal, stacksRows ? 6 : 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }

    private func toggle() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.12)) {
            isOpen.toggle()
        }
    }
}
