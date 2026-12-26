import CoreProtocol
import GameController
import SwiftUI

@MainActor
final class ControllerReader {
    private var controller: GCController?
    private var onChange: ((GamepadState?) -> Void)?

    func read(_ next: GCController?, onChange: @escaping (GamepadState?) -> Void) {
        self.onChange = onChange
        guard next !== controller else {
            return
        }
        controller?.input.inputStateAvailableHandler = nil
        controller.map { Self.setSystemGestures(.enabled, on: $0) }
        controller = next
        guard let next else {
            onChange(nil)
            return
        }
        Self.setSystemGestures(.disabled, on: next)
        let input = next.input
        input.queue = .main
        input.inputStateQueueDepth = 20
        input.inputStateAvailableHandler = { [weak self] input in
            var states: [GamepadState] = []
            while let state = input.nextInputState() {
                states.append(GamepadState(state))
            }
            MainActor.assumeIsolated {
                for state in states {
                    self?.onChange?(state)
                }
            }
        }
        onChange(GamepadState(input.capture()))
    }

    func stop() {
        read(nil, onChange: onChange ?? { _ in })
        onChange = nil
    }

    private static func setSystemGestures(
        _ state: GCControllerElement.SystemGestureState,
        on controller: GCController
    ) {
        let profile = controller.physicalInputProfile
        let home = profile.buttons[GCInputButtonHome]
        for button in profile.allButtons where button !== home && button.isBoundToSystemGesture {
            button.preferredSystemGestureState = state
        }
    }
}

private extension GamepadState {
    init(_ input: any GCDevicePhysicalInputState) {
        let pressed: [(GCButtonElementName, GamepadButtons)] = [
            (.a, .a), (.b, .b), (.x, .x), (.y, .y),
            (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
            (.leftThumbstickButton, .leftStick), (.rightThumbstickButton, .rightStick),
            (.menu, .menu), (.options, .options)
        ]
        var buttons = pressed.reduce(into: GamepadButtons()) { buttons, item in
            if input.buttons[item.0]?.pressedInput.isPressed == true {
                buttons.insert(item.1)
            }
        }
        if let pad = input.dpads[.directionPad] {
            for (direction, button) in [
                (pad.up, GamepadButtons.up),
                (pad.down, .down),
                (pad.left, .left),
                (pad.right, .right)
            ]
                where direction.isPressed {
                buttons.insert(button)
            }
        }
        self.init(
            leftStick: Self.stick(input.dpads[.leftThumbstick]),
            rightStick: Self.stick(input.dpads[.rightThumbstick]),
            leftTrigger: Self.trigger(input.buttons[.leftTrigger]),
            rightTrigger: Self.trigger(input.buttons[.rightTrigger]),
            buttons: buttons
        )
    }

    static func stick(_ element: (any GCDirectionPadElement)?) -> GamepadStick {
        element.map { GamepadStick(right: Double($0.xyAxes.value.x), up: Double($0.xyAxes.value.y)) } ?? .center
    }

    static func trigger(_ element: (any GCButtonElement)?) -> UInt8 {
        UInt8((min(max(element?.pressedInput.value ?? 0, 0), 1) * 255).rounded())
    }
}

struct HardwareObserverModifier: ViewModifier {
    let store: WorkspaceStore
    let isObserving: Bool
    let isPad: Bool

    func body(content: Content) -> some View {
        content
            .modifier(HardwareInputObserverModifier { isConnected, hasKeyboard in
                if isObserving {
                    store.hardwareChanged(hasInput: isConnected, hasKeyboard: hasKeyboard, isPad: isPad)
                }
            })
            .modifier(ControllerObserverModifier(store: store, isObserving: isObserving))
    }
}

struct ControllerObserverModifier: ViewModifier {
    let store: WorkspaceStore
    let isObserving: Bool

    private var isPlaying: Bool {
        isObserving && store.screenSetup.hasGamepad
    }

    @State private var reader = ControllerReader()

    func body(content: Content) -> some View {
        content
            .handlesGameControllerEvents(matching: isPlaying ? .gamepad : [])
            .onChange(of: isPlaying, initial: true) { read() }
            .onChange(of: store.isEffectiveInputEnabled) { store.offerController() }
            .onAppear { read() }
            .onDisappear { reader.stop() }
            .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in read() }
            .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in read() }
    }

    private func read() {
        guard isObserving else {
            return
        }
        let controller = GCController.controllers().last { $0.extendedGamepad != nil }
        store.controllerConnected(controller != nil)
        reader.read(isPlaying ? controller : nil) { [store] state in
            store.useGamepad { $0.controller = state ?? .neutral }
        }
    }
}
