import CoreProtocol
import SwiftUI

struct GamepadControlView: View {
    let store: WorkspaceStore
    let control: GamepadControl
    let size: CGSize
    let isMoving: Bool
    let onMove: (CGSize) -> Void

    private static let step: CGFloat = 16

    @ScaledMetric(relativeTo: .caption2) private var textScale: CGFloat = 1

    private var look: GamepadLook {
        store.productivity.gamepadLook
    }

    var body: some View {
        face
            .frame(width: size.width, height: size.height)
            .overlay {
                if isMoving {
                    GamepadPlate.shape(isRound: control.isRound)
                        .strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(control.title))
            .accessibilityValue(value)
            .accessibilityAddTraits(control.part == nil ? [] : .isButton)
            .accessibilityActions { actions }
            .accessibilityIdentifier("gamepad.\(control.rawValue)")
    }

    @ViewBuilder
    private var face: some View {
        switch control {
        case .leftStick: GamepadStickFace(size: size.width, isPushed: look.pressed.contains(.leftStick))
        case .rightStick: GamepadStickFace(size: size.width, isPushed: look.pressed.contains(.rightStick))
        case .directions: GamepadDirectionsFace(pressed: look.pressed)
        case .a: lettered("A")
        case .b: lettered("B")
        case .x: lettered("X")
        case .y: lettered("Y")
        case .leftShoulder: lettered("L")
        case .rightShoulder: lettered("R")
        case .leftTrigger: lettered("LT")
        case .rightTrigger: lettered("RT")
        case .options: symbol("square.on.square")
        case .menu: symbol("line.3.horizontal")
        }
    }

    private var isPressed: Bool {
        control.part.map(look.pressed.contains) == true
    }

    private var key: String? {
        store.usesDirectGamepad ? nil : control.part.flatMap(store.gamepad.settings.key).map(\.title)
    }

    private var value: Text {
        key.map { Text(verbatim: $0) } ?? Text(verbatim: "")
    }

    @ViewBuilder
    private var actions: some View {
        if isMoving {
            moveAction("Move Up", CGSize(width: 0, height: -Self.step))
            moveAction("Move Down", CGSize(width: 0, height: Self.step))
            moveAction("Move to the Left", CGSize(width: -Self.step, height: 0))
            moveAction("Move to the Right", CGSize(width: Self.step, height: 0))
        } else {
            playActions
        }
    }

    private func moveAction(_ title: LocalizedStringResource, _ step: CGSize) -> some View {
        Button { onMove(step) } label: { Text(title) }
    }

    @ViewBuilder
    private var playActions: some View {
        switch control {
        case .leftStick:
            action(.moveUp, GamepadState(leftStick: GamepadStick(right: 0, up: 1)))
            action(.moveDown, GamepadState(leftStick: GamepadStick(right: 0, up: -1)))
            action(.moveLeft, GamepadState(leftStick: GamepadStick(right: -1, up: 0)))
            action(.moveRight, GamepadState(leftStick: GamepadStick(right: 1, up: 0)))
        case .directions:
            action(.up, GamepadState(buttons: .up))
            action(.down, GamepadState(buttons: .down))
            action(.left, GamepadState(buttons: .left))
            action(.right, GamepadState(buttons: .right))
        case .rightStick:
            EmptyView()
        case .a, .b, .x, .y, .leftShoulder, .rightShoulder, .leftTrigger, .rightTrigger, .options, .menu:
            Button { store.tapGamepad(control.tap) } label: { Text(control.title) }
        }
    }

    private func action(_ part: GamepadPart, _ state: GamepadState) -> some View {
        Button { store.tapGamepad(state) } label: { Text(part.title) }
    }

    private func lettered(_ letter: String) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: letter)
                .font(.system(size: control.isRound ? 22 : 17, weight: .bold, design: .rounded))
            keyName(size: 10)
        }
        .foregroundStyle(isPressed ? .black : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GamepadPlate(isPressed: isPressed, isRound: control.isRound))
    }

    private func symbol(_ name: String) -> some View {
        VStack(spacing: 1) {
            Image(systemName: name)
                .font(.system(size: 14, weight: .bold))
                .frame(height: 16)
            keyName(size: 9, margin: 5)
        }
        .foregroundStyle(isPressed ? .black : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GamepadPlate(isPressed: isPressed, isRound: true))
    }

    @ViewBuilder
    private func keyName(size: CGFloat, margin: CGFloat = 6) -> some View {
        if let key {
            Text(verbatim: key)
                .font(.system(size: size * min(max(1, textScale), 1.4), weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, margin)
        }
    }
}

private extension GamepadControl {
    var isRound: Bool {
        ![.leftShoulder, .rightShoulder, .leftTrigger, .rightTrigger].contains(self)
    }
}

struct GamepadPlate: ViewModifier {
    let isPressed: Bool
    let isRound: Bool

    static let disc = Color.black.opacity(0.4)

    static func shape(isRound: Bool) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: isRound ? 100 : 16, style: .continuous)
    }

    func body(content: Content) -> some View {
        let shape = Self.shape(isRound: isRound)
        content
            .background(isPressed ? .white.opacity(0.92) : .black.opacity(0.5), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.65), lineWidth: 1.5) }
            .scaleEffect(isPressed ? 0.94 : 1)
    }
}

struct GamepadStickFace: View {
    let size: CGFloat
    let isPushed: Bool
    var share = CGSize.zero

    var body: some View {
        Circle()
            .fill(GamepadPlate.disc)
            .strokeBorder(.white.opacity(isPushed ? 1 : 0.6), lineWidth: isPushed ? 3 : 1.5)
            .overlay {
                Circle()
                    .fill(.white.opacity(share == .zero ? 0.4 : 0.85))
                    .frame(width: size * 0.42, height: size * 0.42)
                    .offset(
                        x: share.width * GamepadTouchEngine.travel,
                        y: share.height * GamepadTouchEngine.travel
                    )
            }
            .frame(width: size, height: size)
    }
}

private struct GamepadDirectionsFace: View {
    let pressed: Set<GamepadPart>

    private struct Arm: Identifiable {
        let id: GamepadPart
        let symbol: String
        let edge: UnitPoint
    }

    private static let arms = [
        Arm(id: .up, symbol: "chevron.up", edge: .top), Arm(id: .down, symbol: "chevron.down", edge: .bottom),
        Arm(id: .left, symbol: "chevron.left", edge: .leading), Arm(
            id: .right,
            symbol: "chevron.right",
            edge: .trailing
        )
    ]

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width / 3
            ZStack {
                Circle()
                    .fill(GamepadPlate.disc)
                    .strokeBorder(.white.opacity(0.6), lineWidth: 1.5)
                ForEach(Self.arms) { arm in
                    let isPressed = pressed.contains(arm.id)
                    Image(systemName: arm.symbol)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(isPressed ? .black : .white)
                        .frame(width: side, height: side)
                        .background(.white.opacity(isPressed ? 0.92 : 0), in: .rect(cornerRadius: 10))
                        .position(
                            x: proxy.size.width / 2 + (arm.edge.x - 0.5) * side * 1.8,
                            y: proxy.size.height / 2 + (arm.edge.y - 0.5) * side * 1.8
                        )
                }
            }
        }
    }
}
