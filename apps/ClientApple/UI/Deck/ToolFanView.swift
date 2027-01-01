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
    static let pages: [ScreenTool] = [.commands, .windows, .mac]
    static let overTheGamepad: [ScreenTool] = [.windows, .mac]
}

extension ScreenTool {
    var detail: LocalizedStringResource? {
        switch self {
        case .commands: "Find any menu command"
        case .windows: "Fit, move and switch windows"
        case .mac: "Sound, files, lock and care"
        case .pointer, .touch, .split, .keyboard: nil
        }
    }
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
    let blocked: BlockNotice?
    let macLine: String
    let listFrame: CGRect
    var isLeftHanded = false
    @Binding var isOpen: Bool
    let onSelect: (ScreenTool) -> Void
    let onEnd: () -> Void

    @Environment(\.vetroOptics) private var optics
    private var reduceMotion: Bool { optics.motion != .full }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var preferredWidth: CGFloat = 314
    @State private var isResting = false
    private static let restDelay: Duration = .seconds(3)
    private static let inset: CGFloat = 10
    private static let columnWidths: ClosedRange<CGFloat> = 248 ... 276

    var displays: DisplayShortcuts?
    var keyboardChoice: KeyboardChoice?
    var speak: (() -> Void)?
    var gamepad: GamepadTools?

    private var width: CGFloat {
        min(listFrame.width, max(288, preferredWidth))
    }

    private var columnWidth: CGFloat? {
        let room = (listFrame.width - 4 * Self.inset - 1) / 2
        return room < Self.columnWidths.lowerBound ? nil : min(room, Self.columnWidths.upperBound)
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
            if blocked != nil, !isOpen {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, KitTint.caution.color)
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityHidden(true)
            }
        }
        .opacity(isResting && optics.glass && blocked == nil && isOverPicture ? 0.45 : 1)
        .accessibilityLabel("Vetro Controls")
        .accessibilityInputLabels(["Vetro Controls", "V"])
        .accessibilityValue(Text(blocked?.title ?? (setup.model == .pointer ? "Pointer" : "Touch")))
        .accessibilityHint(isOpen ? "Closes the controls" : "Changes how you control the Mac")
        .accessibilityIdentifier("workspace.toolButton")
    }

    private var alignment: Alignment {
        if gamepad != nil {
            return .bottom
        }
        let isBeside = listFrame.maxY > 0
        return switch (isBeside, isLeftHanded) {
        case (true, true): .leading
        case (true, false): .trailing
        case (false, true): .bottomLeading
        case (false, false): .bottomTrailing
        }
    }

    private var panel: some View {
        ViewThatFits {
            column
            if let columnWidth {
                columns(width: columnWidth)
            }
            scrollingColumn
        }
        .background(palette.card.color)
        .clipShape(.rect(cornerRadius: KitRadius.panel, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: KitRadius.panel).strokeBorder(.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .frame(width: listFrame.width, height: listFrame.height, alignment: alignment)
        .offset(x: listFrame.midX, y: listFrame.midY)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, toggle)
    }

    private var column: some View {
        VStack(spacing: 6) {
            choices
            Divider()
            pages
            Divider()
            endRow
        }
        .padding(Self.inset)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func columns(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: Self.inset) {
            VStack(spacing: 6) { choices }
                .frame(width: width)
                .accessibilityElement(children: .contain)
            Divider()
            VStack(spacing: 6) {
                pages
                Divider()
                endRow
            }
            .frame(width: width)
            .accessibilityElement(children: .contain)
        }
        .padding(Self.inset)
        .fixedSize()
    }

    private var scrollingColumn: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 6) {
                    choices
                    Divider()
                    pages
                }
                .padding(Self.inset)
            }
            .scrollIndicatorsFlash(onAppear: true)
            Divider()
            endRow
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(Self.inset)
        }
        .frame(width: width)
    }

    @ViewBuilder private var choices: some View {
        if let blocked {
            FanReason(notice: blocked, stacks: stacksRows)
            Divider()
        }
        if let gamepad {
            ForEach(GamepadTool.allCases) { tool in
                gamepadRow(tool, of: gamepad)
            }
        } else {
            if let displays {
                DisplayShortcuts(
                    choices: displays.choices,
                    isEnabled: displays.isEnabled,
                    select: displays.select,
                    asList: stacksRows || displays.choices.count > 2
                )
                Divider()
            }
            FanSegments(options: facts.fingerOptions(in: setup), stacks: stacksRows, select: choose)
            FanNote(text: (setup.model == .pointer ? VetroFunction.pointer : .touch).sentence)
            FanSegments(options: facts.viewOptions(in: setup), stacks: stacksRows, select: choose)
            if !facts.canSplit {
                FanNote(text: FunctionBlock.noRoomToSplit.nextStep)
            }
            keyboardSwitch
            if let keyboardChoice {
                Button(action: keyboardChoice.perform) {
                    FanRow(
                        title: keyboardChoice.target.title(isPad: keyboardChoice.isPad),
                        systemImage: keyboardChoice.target.symbol,
                        accessory: "arrow.left.arrow.right",
                        stacks: stacksRows
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workspace.deviceKeyboard")
            }
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            if let speak {
                dictationRow(speak: speak)
            }
            ForEach(gamepad == nil ? SessionToolGroup.pages : SessionToolGroup.overTheGamepad) { tool in
                pageRow(tool)
            }
        }
    }

    private func toggle() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.12)) {
            isOpen.toggle()
        }
    }
}

private extension ToolFanView {
    var keyboardSwitch: some View {
        let isOn = facts.isSelected(.keyboard, in: setup)
        let title = keyboardChoice.flatMap { setup.isKeyboardShown ? nil : setup.keyboard.title(isPad: $0.isPad) }
            ?? ScreenTool.keyboard.title
        let ink = isOn ? palette.textAction.color : palette.textPrimary.color
        return Button {
            select(.keyboard)
        } label: {
            Group {
                if stacksRows {
                    FanStackedLabel(
                        title: title,
                        systemImage: ScreenTool.keyboard.systemImage,
                        accessory: isOn ? "checkmark" : nil
                    )
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: ScreenTool.keyboard.systemImage).frame(width: 21)
                        Text(title).fixedSize(horizontal: false, vertical: true)
                        if isOn {
                            Image(systemName: "checkmark").font(.caption.weight(.bold))
                        }
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(ink.opacity(isOn ? 0.13 : 0.055), in: .rect(cornerRadius: KitRadius.inner))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(ScreenTool.keyboard.hint))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .fanTool(.keyboard)
    }

    func pageRow(_ tool: ScreenTool) -> some View {
        Button {
            select(tool)
        } label: {
            FanRow(
                title: tool.title,
                detail: tool.detail.map { Text($0) },
                systemImage: tool.systemImage,
                accessory: "chevron.forward",
                stacks: stacksRows
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tool.title))
        .accessibilityHint(Text(tool.hint))
        .fanTool(tool)
    }

    func dictationRow(speak: @escaping () -> Void) -> some View {
        let dictation = VetroFunction.dictation
        let block = dictation.block(facts)
        return Button {
            toggle()
            speak()
        } label: {
            FanRow(
                title: dictation.title,
                detail: Text(dictation.sentence),
                systemImage: dictation.glyph.systemImage,
                stacks: stacksRows
            )
        }
        .buttonStyle(.plain)
        .disabled(block != nil)
        .accessibilityLabel(Text(dictation.title))
        .accessibilityHint(block.map { Text(verbatim: $0.text) } ?? Text(dictation.sentence))
        .accessibilityIdentifier("workspace.dictate")
    }

    func gamepadRow(_ tool: GamepadTool, of gamepad: GamepadTools) -> some View {
        Button {
            toggle()
            gamepad.perform(tool)
        } label: {
            FanRow(
                title: tool.title(touchesPicture: gamepad.touchesPicture),
                systemImage: tool.systemImage(touchesPicture: gamepad.touchesPicture),
                stacks: stacksRows
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workspace.gamepad.\(tool.rawValue)")
    }

    var endRow: some View {
        let end = VetroFunction.endSession
        return Button {
            toggle()
            onEnd()
        } label: {
            FanRow(
                title: end.title,
                detail: Text(verbatim: macLine),
                systemImage: end.glyph.systemImage,
                symbolInk: palette.textPrimary.color,
                stacks: stacksRows
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(end.title))
        .accessibilityValue(Text(verbatim: macLine))
        .accessibilityHint(Text(end.sentence))
        .accessibilityIdentifier("workspace.disconnectButton")
        .home(.endSession)
    }

    func choose(_ option: FanOption) {
        toggle()
        option.tool.map(onSelect)
    }

    func select(_ tool: ScreenTool) {
        toggle()
        onSelect(tool)
    }
}

private extension View {
    func fanTool(_ tool: ScreenTool) -> some View {
        accessibilityIdentifier("workspace.tool.\(tool.rawValue)")
            .home(of: tool.function, shape: .rect(cornerRadius: KitRadius.inner), tint: KitTint.blue.color)
    }
}
