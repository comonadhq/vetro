import CoreProtocol
import Foundation

extension GameKey {
    static let choices: [GameKey] = MouseButton.allCases.map(GameKey.mouse)
        + named.map { .key($0.0) } + typed.map { .key($0.0) }

    private static let named: [(UInt16, LocalizedStringResource)] = [
        (MacKeycodeMap.space, "Space"), (MacKeycodeMap.returnKey, "Return"), (MacKeycodeMap.escape, "Escape"),
        (MacKeycodeMap.tab, "Tab"), (MacKeycodeMap.shift, "Shift"), (MacKeycodeMap.control, "Control"),
        (MacKeycodeMap.option, "Option"), (MacKeycodeMap.command, "Command"),
        (MacKeycodeMap.deleteBackward, "Delete"),
        (MacKeycodeMap.upArrow, "Up Arrow"), (MacKeycodeMap.downArrow, "Down Arrow"),
        (MacKeycodeMap.leftArrow, "Left Arrow"), (MacKeycodeMap.rightArrow, "Right Arrow")
    ]

    private static let typed: [(UInt16, String)] = zip(0x04..., "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890")
        .compactMap { usage, name in
            MacKeycodeMap.macVirtualKey(forHIDUsage: UInt16(usage)).map { ($0, String(name)) }
        }

    var title: String {
        switch self {
        case .mouse(.left): String(localized: "Left Click")
        case .mouse(.right): String(localized: "Right Click")
        case .mouse(.middle): String(localized: "Middle Click")
        case .mouse(.back): String(localized: "Mouse Button 4")
        case .mouse(.forward): String(localized: "Mouse Button 5")
        case let .key(key):
            Self.named.first { $0.0 == key }.map { String(localized: $0.1) }
                ?? Self.typed.first { $0.0 == key }?.1 ?? ""
        }
    }
}

extension GamepadPart {
    var title: LocalizedStringResource {
        switch self {
        case .moveUp: "Left Stick Up"
        case .moveDown: "Left Stick Down"
        case .moveLeft: "Left Stick to the Left"
        case .moveRight: "Left Stick to the Right"
        case .up: "Direction Pad Up"
        case .down: "Direction Pad Down"
        case .left: "Direction Pad Left"
        case .right: "Direction Pad Right"
        case .a: "Button A"
        case .b: "Button B"
        case .x: "Button X"
        case .y: "Button Y"
        case .leftShoulder: "Left Shoulder"
        case .rightShoulder: "Right Shoulder"
        case .leftTrigger: "Left Trigger"
        case .rightTrigger: "Right Trigger"
        case .leftStick: "Left Stick Past Its Ring"
        case .rightStick: "Press of the Right Stick"
        case .options: "Options"
        case .menu: "Menu"
        }
    }
}

extension GamepadControl {
    private enum Content {
        case part(GamepadPart)
        case area(LocalizedStringResource)
    }

    private var content: Content {
        switch self {
        case .leftStick: .area("Left Stick")
        case .rightStick: .area("Right Stick")
        case .directions: .area("Direction Pad")
        case .a: .part(.a)
        case .b: .part(.b)
        case .x: .part(.x)
        case .y: .part(.y)
        case .leftShoulder: .part(.leftShoulder)
        case .rightShoulder: .part(.rightShoulder)
        case .leftTrigger: .part(.leftTrigger)
        case .rightTrigger: .part(.rightTrigger)
        case .options: .part(.options)
        case .menu: .part(.menu)
        }
    }

    var part: GamepadPart? {
        if case let .part(part) = content { part } else { nil }
    }

    var title: LocalizedStringResource {
        switch content {
        case let .part(part): part.title
        case let .area(title): title
        }
    }
}
