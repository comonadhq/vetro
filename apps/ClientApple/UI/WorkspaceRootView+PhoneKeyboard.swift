import SwiftUI

private let palette = KitPalette.standard

enum CompositionPlace {
    static let height: CGFloat = 44
    static let gap: CGFloat = 8
    static let widest: CGFloat = 420

    private static let edge: CGFloat = 12

    static func frame(in layout: WorkspaceLayoutRects, isLeftHanded: Bool = false) -> CGRect? {
        guard let keyboard = layout.keyboard, [.row, .sides].contains(keyboard.arrangement) else {
            return nil
        }
        let isBesideKeys = keyboard.arrangement == .sides
        let area = isBesideKeys ? layout.trackpadFrame ?? .zero : keyboard.free(in: keyboard.frame)
        let bottom = isBesideKeys ? area.maxY : area.minY
        let button = FoldGeometryAdapter.toolButtonSize + 2 * FoldGeometryAdapter.toolButtonInset
        return CGRect(
            x: area.minX + (isLeftHanded ? button : edge),
            y: bottom - gap - height,
            width: min(widest, area.width - edge - button),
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
            .accessibilityElement()
            .accessibilityLabel("Not sent yet")
            .accessibilityValue(Text(verbatim: text))
            .accessibilityIdentifier("workspace.composition")
    }
}

struct KeyboardSwapButton: View {
    let keyboard: KeyboardKind
    let isPad: Bool
    let onSwap: () -> Void

    private var name: LocalizedStringResource {
        switch keyboard {
        case .phone: "Mac Keyboard"
        case .mac: isPad ? "iPad Keyboard" : "iPhone Keyboard"
        }
    }

    var body: some View {
        Button(action: onSwap) {
            Image(systemName: keyboard == .phone ? "keyboard" : "globe")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: FoldGeometryAdapter.swapButtonSize, height: FoldGeometryAdapter.swapButtonSize)
                .contentShape(.circle.inset(by: -4))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .sensoryFeedback(.selection, trigger: keyboard)
        .accessibilityLabel(Text(name))
        .accessibilityIdentifier("workspace.swapKeyboard")
    }
}

extension WorkspaceRootView {
    func keyboardCapture(layout: WorkspaceLayoutRects) -> some View {
        let shouldCaptureFocus = store.isSceneActive
            && !isAnyModalPresented
            && !store.faceIDLockController.shouldBlockVideoFrames
        return PhysicalKeyboardCaptureView(
            store: store,
            shouldCaptureFocus: shouldCaptureFocus,
            phoneTextPlace: CompositionPlace.frame(in: layout, isLeftHanded: store.isLeftHanded) ?? .zero,
            isTextReachable: shouldCaptureFocus && !isToolFanOpen
        )
        .frame(width: 0, height: 0)
    }

    @ViewBuilder
    func phoneKeyboardLayer(layout: WorkspaceLayoutRects, buttonCenter: CGPoint) -> some View {
        if store.canSwapKeyboard, layout.keyboard != nil, !isToolFanOpen, !store.screenState.isSpeedCardOpen {
            KeyboardSwapButton(keyboard: store.screenSetup.keyboard, isPad: isPadIdiom) {
                withAnimation(Self.layoutAnimation(reduceMotion: reduceMotion)) {
                    store.swapKeyboard(to: store.screenSetup.keyboard == .mac ? .phone : .mac)
                }
            }
            .home(.deviceKeyboard)
            .position(FoldGeometryAdapter.swapButtonCenter(from: buttonCenter, in: layout))
            .transition(.opacity)
        }
        if store.isPhoneKeyboardOpen, !store.screenState.composition.isEmpty,
           let frame = CompositionPlace.frame(in: layout, isLeftHanded: store.isLeftHanded) {
            CompositionBubble(text: store.screenState.composition)
                .frame(width: frame.width, height: frame.height, alignment: .leading)
                .background(measureRegionFrame { WorkspaceMeasuredFrames(compositionFrame: $0) })
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
        }
    }
}
