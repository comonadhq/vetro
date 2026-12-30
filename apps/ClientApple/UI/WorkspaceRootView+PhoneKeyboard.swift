import SwiftUI

private let palette = KitPalette.standard

enum CompositionPlace {
    static let height: CGFloat = 44
    static let gap: CGFloat = 8
    static let widest: CGFloat = 420

    static let edge: CGFloat = 12

    static func frame(in layout: WorkspaceLayoutRects) -> CGRect? {
        guard let keyboard = layout.keyboard, [.row, .sides].contains(keyboard.arrangement) else {
            return nil
        }
        let isBesideKeys = keyboard.arrangement == .sides
        let row = keyboard.free(in: keyboard.frame)
        let area = isBesideKeys ? layout.trackpadFrame ?? .zero : layout.trackpadFrame.map { trackpad in
            let (left, right) = (max(row.minX, trackpad.minX), min(row.maxX, trackpad.maxX))
            return CGRect(x: left, y: row.minY, width: right - left, height: row.height)
        } ?? row
        let bottom = isBesideKeys ? area.maxY : area.minY
        return CGRect(
            x: area.minX + edge,
            y: bottom - gap - height,
            width: min(widest, area.width - 2 * edge),
            height: height
        )
    }
}

struct CompositionBubble: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.body)
            .underline()
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .lineLimit(1)
            .truncationMode(.head)
            .foregroundStyle(palette.textPrimary.color)
            .padding(.horizontal, 14)
            .frame(height: CompositionPlace.height)
            .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
            .pillHighlight()
            .accessibilityElement()
            .accessibilityLabel("Not sent yet")
            .accessibilityValue(Text(verbatim: text))
            .accessibilityIdentifier("workspace.composition")
    }
}

extension KeyboardKind {
    func title(isPad: Bool) -> LocalizedStringResource {
        switch self {
        case .mac: "Mac Keyboard"
        case .phone: isPad ? "iPad Keyboard" : "iPhone Keyboard"
        }
    }

    var symbol: String { self == .mac ? "keyboard" : "globe" }
}

struct KeyboardChoice {
    let target: KeyboardKind
    let isPad: Bool
    let perform: () -> Void
}

struct KeyboardSwapButton: View {
    let choice: KeyboardChoice

    var body: some View {
        Button(action: choice.perform) {
            Image(systemName: choice.target.symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: FoldGeometryAdapter.swapButtonSize, height: FoldGeometryAdapter.swapButtonSize)
                .contentShape(.circle.inset(by: -FoldGeometryAdapter.swapButtonMargin))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .sensoryFeedback(.selection, trigger: choice.target)
        .accessibilityLabel(Text(choice.target.title(isPad: choice.isPad)))
        .accessibilityIdentifier("workspace.swapKeyboard")
    }
}

extension WorkspaceRootView {
    var keyboardChoice: KeyboardChoice? {
        guard let target = store.keyboardAlternative else { return nil }
        return KeyboardChoice(target: target, isPad: isPadIdiom) {
            guard store.keyboardAlternative == target, !store.isPalmOnControls else { return }
            withAnimation(Self.layoutAnimation(reduceMotion: reduceMotion)) {
                isToolFanOpen = false
                store.swapKeyboard(to: target)
                if !store.screenSetup.isKeyboardShown {
                    selectTool(.keyboard)
                }
            }
        }
    }

    func keyboardCapture(places: SessionPlaces) -> some View {
        PhysicalKeyboardCaptureView(
            store: store,
            shouldCaptureFocus: capturesHardwareKeys,
            phoneTextPlace: places.frame(of: .composition) ?? .zero,
            isTextReachable: capturesHardwareKeys && !isToolFanOpen
        )
        .frame(width: 0, height: 0)
    }

    @ViewBuilder
    func phoneKeyboardLayer(places: SessionPlaces) -> some View {
        if places.frame(of: .keyboardSwap) != nil, !isToolFanOpen, let keyboardChoice {
            KeyboardSwapButton(choice: keyboardChoice)
                .home(.deviceKeyboard)
                .gesture(PalmGuard(store: store))
                .placed(.keyboardSwap, in: places)
                .transition(.opacity)
        }
        if store.isPasswordInputActive, !isToolFanOpen, let bar = places.frame(of: .passwordBar) {
            PasswordInputBarView(store: store)
                .frame(width: bar.width, height: bar.height)
                .gesture(PalmGuard(store: store))
                .placed(.passwordBar, in: places)
                .transition(.opacity)
        } else if store.isPhoneKeyboardOpen, !store.screenState.composition.isEmpty,
                  let bubble = places.frame(of: .composition) {
            CompositionBubble(text: store.screenState.composition)
                .frame(width: bubble.width, alignment: .leading)
                .background(measureRegionFrame { WorkspaceMeasuredFrames(compositionFrame: $0) })
                .placed(.composition, in: places)
                .allowsHitTesting(false)
        }
    }
}
