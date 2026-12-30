import CoreProtocol
import Foundation

public protocol VirtualMousePort: Sendable {
    func send(_ report: Data) throws(InputEngineError)
    func close()
}

public struct RelativeMouseState: Equatable, Sendable {
    public static let axisRange: ClosedRange<Int16> = -32767 ... 32767
    public static let validButtonMask: UInt8 = 0x07
    public static let leftButtonMask: UInt8 = 0x01
    public static let neutral = Self(buttons: 0, deltaX: 0, deltaY: 0)

    public let buttons: UInt8
    public let deltaX: Int16
    public let deltaY: Int16

    public init(buttons: UInt8 = 0, deltaX: Int16 = 0, deltaY: Int16 = 0) {
        self.buttons = buttons & Self.validButtonMask
        self.deltaX = min(max(deltaX, Self.axisRange.lowerBound), Self.axisRange.upperBound)
        self.deltaY = min(max(deltaY, Self.axisRange.lowerBound), Self.axisRange.upperBound)
    }

    public static func clamped(deltaX: Int, deltaY: Int, buttons: UInt8 = 0) -> Self {
        let lower = Int(axisRange.lowerBound)
        let upper = Int(axisRange.upperBound)
        return Self(
            buttons: buttons,
            deltaX: Int16(min(max(deltaX, lower), upper)),
            deltaY: Int16(min(max(deltaY, lower), upper))
        )
    }
}

public enum RelativeMouseReport {
    public static let reportID: UInt8 = 1
    public static let reportByteCount = 6

    public static let descriptor = Data(
        [
            0x05, 0x01,
            0x09, 0x02,
            0xA1, 0x01,
            0x09, 0x01,
            0xA1, 0x00,
            0x85, reportID,
            0x05, 0x09,
            0x19, 0x01,
            0x29, 0x03,
            0x15, 0x00,
            0x25, 0x01,
            0x75, 0x01,
            0x95, 0x03,
            0x81, 0x02,
            0x75, 0x05,
            0x95, 0x01,
            0x81, 0x03,
            0x05, 0x01,
            0x09, 0x30,
            0x09, 0x31,
            0x16, 0x01, 0x80,
            0x26, 0xFF, 0x7F,
            0x75, 0x10,
            0x95, 0x02,
            0x81, 0x06,
            0xC0,
            0xC0
        ]
    )

    public static func encode(_ state: RelativeMouseState) -> Data {
        let dx = UInt16(bitPattern: state.deltaX)
        let dy = UInt16(bitPattern: state.deltaY)
        return Data([
            reportID,
            state.buttons & RelativeMouseState.validButtonMask,
            UInt8(truncatingIfNeeded: dx),
            UInt8(truncatingIfNeeded: dx >> 8),
            UInt8(truncatingIfNeeded: dy),
            UInt8(truncatingIfNeeded: dy >> 8)
        ])
    }

    public static func decode(_ data: Data) -> RelativeMouseState? {
        guard data.count == reportByteCount else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == reportID, (bytes[1] & ~RelativeMouseState.validButtonMask) == 0 else { return nil }
        let dx = Int16(bitPattern: UInt16(bytes[2]) | (UInt16(bytes[3]) << 8))
        let dy = Int16(bitPattern: UInt16(bytes[4]) | (UInt16(bytes[5]) << 8))
        guard RelativeMouseState.axisRange.contains(dx), RelativeMouseState.axisRange.contains(dy) else {
            return nil
        }
        return RelativeMouseState(buttons: bytes[1], deltaX: dx, deltaY: dy)
    }
}
