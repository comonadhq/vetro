import CoreProtocol
import Foundation

public protocol VirtualGamepadPort: Sendable {
    func send(_ report: Data) throws(InputEngineError)
    func close()
}

public enum GamepadReport {
    static let reportID: UInt8 = 1

    public static let descriptor = Data(
        [0x05, 0x01, 0x09, 0x05, 0xA1, 0x01, 0x85, reportID]
            + stick(axes: [0x30, 0x31])
            + stick(axes: [0x32, 0x35])
            + triggers
            + directions
            + buttons
            + menus
            + [0xC0]
    )

    private static func stick(axes: [UInt8]) -> [UInt8] {
        [0x05, 0x01, 0x09, 0x01, 0xA1, 0x00]
            + axes.flatMap { [0x09, $0] }
            + [0x16, 0x01, 0x80, 0x26, 0xFF, 0x7F, 0x75, 0x10, 0x95, 0x02, 0x81, 0x02, 0xC0]
    }

    private static let triggers: [UInt8] = [
        0x05, 0x09, 0x09, 0x07, 0x09, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x02, 0x81, 0x02
    ]

    private static let directions: [UInt8] = [
        0x05, 0x01, 0x09, 0x90, 0x09, 0x91, 0x09, 0x92, 0x09, 0x93,
        0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x04, 0x81, 0x02
    ]

    private static let buttons: [UInt8] = [
        0x05, 0x09, 0x19, 0x01, 0x29, 0x06, 0x95, 0x06, 0x81, 0x02, 0x19, 0x09, 0x29, 0x0A, 0x95, 0x02, 0x81, 0x02
    ]

    private static let menus: [UInt8] = [
        0x05, 0x0C, 0x0A, 0x04, 0x02, 0x0A, 0x09, 0x02, 0x0A, 0x23, 0x02, 0x95, 0x03, 0x81, 0x02,
        0x95, 0x01, 0x81, 0x03
    ]

    private static let bits: [GamepadButtons] = [
        .up, .down, .right, .left, .a, .b, .x, .y, .leftShoulder, .rightShoulder, .leftStick, .rightStick,
        .menu, .options
    ]

    public static func encode(_ state: GamepadState) -> Data {
        let axes = [state.leftStick.x, state.leftStick.y, state.rightStick.x, state.rightStick.y]
        let pressed = bits.enumerated().reduce(UInt16(0)) { pressed, bit in
            state.buttons.contains(bit.element) ? pressed | 1 << bit.offset : pressed
        }
        return Data(
            [reportID]
                + axes.flatMap { littleEndian(UInt16(bitPattern: $0)) }
                + [state.leftTrigger, state.rightTrigger]
                + littleEndian(pressed)
        )
    }

    private static func littleEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }
}
