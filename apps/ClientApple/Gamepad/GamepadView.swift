import SwiftUI

struct GamepadView: View {
    let store: WorkspaceStore
    let layout: GamepadLayout
    let board: CGRect?
    let readsTilt: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var look: GamepadLook {
        store.productivity.gamepadLook
    }

    var body: some View {
        let isMoving = store.gamepad.isMoving
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if let board {
                Rectangle()
                    .fill(DeckPalette.trackpad.color)
                    .placed(in: CGRect(x: board.minX, y: board.minY, width: board.width, height: board.height))
            }
            if store.showsGamepadControls {
                ForEach(GamepadControl.allCases, id: \.self) { control in
                    let frame = layout.frame(of: control)
                    GamepadControlView(store: store, control: control, size: frame.size, isMoving: isMoving) { step in
                        let place = CGPoint(x: frame.midX + step.width, y: frame.midY + step.height)
                        store.moveGamepadControl(control, to: place, in: layout)
                    }
                    .opacity(thumb(on: control) == nil ? 1 : 0)
                    .placed(in: frame)
                }
                .allowsHitTesting(false)
                thumbStick(.leftStick)
                thumbStick(.rightStick)
                GeometryReader { proxy in
                    GamepadTouchView(
                        store: store,
                        layout: layout,
                        origin: board?.origin ?? .zero,
                        isMoving: isMoving,
                        steersByTilt: readsTilt && store.gamepad.settings.steersByTilt && !isMoving
                    )
                    .placed(in: board ?? CGRect(origin: .zero, size: proxy.size))
                }
                .accessibilityHidden(true)
            }
            GamepadBar(store: store)
                .placed(in: isMoving ? layout.movingBarFrame : layout.topBarFrame)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: store.showsGamepadControls)
        .closingSheet(isPresented: Binding(
            get: { store.gamepad.isSheetPresented },
            set: { store.setGamepadSheet(isPresented: $0) }
        )) {
            GamepadSheetView(store: store)
        }
    }

    private func thumb(on control: GamepadControl) -> GamepadTouchEngine.Thumb? {
        switch control {
        case .leftStick: look.leftThumb
        case .rightStick: look.rightThumb
        case .directions, .a, .b, .x, .y, .leftShoulder, .rightShoulder, .leftTrigger, .rightTrigger, .options, .menu:
            nil
        }
    }

    @ViewBuilder
    private func thumbStick(_ control: GamepadControl) -> some View {
        if let thumb = thumb(on: control) {
            let size = layout.frame(of: control).width
            GamepadStickFace(
                size: size,
                isPushed: look.pressed.contains(control == .leftStick ? .leftStick : .rightStick),
                share: thumb.share
            )
            .position(thumb.origin)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct GamepadOffer: View {
    static let question: LocalizedStringResource = "Use this controller for the Mac?"

    let store: WorkspaceStore

    var body: some View {
        KitBanner {
            KitBannerSymbol(systemImage: "gamecontroller.fill", tint: .green)
        } message: {
            Text(Self.question)
        } actions: {
            KitBannerButton(
                title: "Use Controller",
                tint: KitPalette.standard.textAction.color,
                action: store.useController
            )
        }
    }
}

private struct GamepadBar: View {
    let store: WorkspaceStore

    var body: some View {
        HStack(spacing: 8) {
            if store.gamepad.isMoving {
                word("Original Places") {
                    store.changeGamepadSettings { $0.moves = [:] }
                }
                word("Done", isMain: true) { store.setGamepadMoving(false) }
            } else {
                let touchesPicture = store.gamepad.touchesPicture
                symbol(
                    touchesPicture ? "gamecontroller.fill" : "hand.point.up.left.fill",
                    label: touchesPicture ? "Show the Gamepad" : "Touch the Mac Picture",
                    action: store.switchGamepadTouches
                )
                symbol("slider.horizontal.3", label: "Gamepad Settings") { store.setGamepadSheet(isPresented: true) }
            }
        }
        .foregroundStyle(.white)
    }

    private func symbol(
        _ systemImage: String,
        label: LocalizedStringResource,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .modifier(GamepadPlate(isPressed: false, isRound: true))
        .accessibilityLabel(Text(label))
    }

    private func word(
        _ title: LocalizedStringResource,
        isMain: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(isMain ? KitTint.blue.color : .black.opacity(0.5), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(isMain ? 0 : 0.65), lineWidth: 1.5) }
    }
}

private extension View {
    func placed(in frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }
}
