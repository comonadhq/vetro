import CoreProtocol
import Foundation

public protocol VirtualKeyboardPort: Sendable {
    func prepare()
    func send(_ report: Data) throws(InputEngineError)
    func close()
}

public extension VirtualKeyboardPort {
    func prepare() {}
}

public struct KeyboardReportState: Equatable, Hashable, Sendable {
    public static let maxSimultaneousKeys = 5
    public static let neutral = Self(modifiers: 0, usages: [])

    public let modifiers: UInt8
    public let usages: [UInt8]

    public init(modifiers: UInt8 = 0, usages: [UInt8] = []) {
        self.modifiers = modifiers
        var unique: [UInt8] = []
        unique.reserveCapacity(min(usages.count, Self.maxSimultaneousKeys))
        for usage in usages where usage != 0 && !unique.contains(usage) {
            unique.append(usage)
            if unique.count == Self.maxSimultaneousKeys {
                break
            }
        }
        self.usages = unique
    }
}

public enum KeyboardReport {
    public static let reportByteCount = 8

    public static let descriptor = Data([
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01,
        0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
        0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x95, 0x05, 0x75, 0x01, 0x91, 0x02,
        0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
        0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x95, 0x05, 0x75, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x81, 0x00,
        0x05, 0xFF, 0x09, 0x03, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,
        0xC0
    ])

    public static func encode(_ state: KeyboardReportState) -> Data {
        var bytes = [UInt8](repeating: 0, count: reportByteCount)
        bytes[0] = state.modifiers
        for (index, usage) in state.usages.prefix(KeyboardReportState.maxSimultaneousKeys).enumerated() {
            bytes[2 + index] = usage
        }
        return Data(bytes)
    }

    public static func decode(_ data: Data) -> KeyboardReportState? {
        guard data.count == reportByteCount else {
            return nil
        }
        let bytes = [UInt8](data)
        guard bytes[1] == 0, bytes[7] == 0 else {
            return nil
        }
        let usages = bytes[2 ..< 7].filter { $0 != 0 }
        return KeyboardReportState(modifiers: bytes[0], usages: usages)
    }

    public static func hidModifiers(for modifiers: KeyModifiers) -> UInt8 {
        var bits: UInt8 = 0
        if modifiers.contains(.control) { bits |= 0x01 }
        if modifiers.contains(.shift) { bits |= 0x02 }
        if modifiers.contains(.option) { bits |= 0x04 }
        if modifiers.contains(.command) { bits |= 0x08 }
        return bits
    }

    public static func hidModifierBit(forMacScancode scancode: UInt16) -> UInt8? {
        switch scancode {
        case 0x3B: 0x01
        case 0x38: 0x02
        case 0x3A: 0x04
        case 0x37: 0x08
        case 0x3E: 0x10
        case 0x3C: 0x20
        case 0x3D: 0x40
        case 0x36: 0x80
        default: nil
        }
    }

    static func modifierFamily(forMacScancode scancode: UInt16) -> KeyModifiers {
        switch scancode {
        case 0x3B, 0x3E: .control
        case 0x38, 0x3C: .shift
        case 0x3A, 0x3D: .option
        case 0x37, 0x36: .command
        default: []
        }
    }

    static func transientModifierBits(for modifiers: KeyModifiers, heldBits: UInt8) -> UInt8 {
        var bits: UInt8 = 0
        if modifiers.contains(.control), (heldBits & 0x11) == 0 { bits |= 0x01 }
        if modifiers.contains(.shift), (heldBits & 0x22) == 0 { bits |= 0x02 }
        if modifiers.contains(.option), (heldBits & 0x44) == 0 { bits |= 0x04 }
        if modifiers.contains(.command), (heldBits & 0x88) == 0 { bits |= 0x08 }
        return bits
    }

    static func heldModifierBits(_ heldBits: UInt8, in modifiers: KeyModifiers) -> UInt8 {
        let wanted = hidModifiers(for: modifiers)
        return heldBits & (wanted | wanted << 4)
    }

    public static func hidUsage(forMacScancode scancode: UInt16) -> UInt8? {
        macScancodeToHIDUsage[scancode]
    }

    private static let macScancodeToHIDUsage: [UInt16: UInt8] = [
        0x00: 0x04, 0x0B: 0x05, 0x08: 0x06, 0x02: 0x07, 0x0E: 0x08, 0x03: 0x09,
        0x05: 0x0A, 0x04: 0x0B, 0x22: 0x0C, 0x26: 0x0D, 0x28: 0x0E, 0x25: 0x0F,
        0x2E: 0x10, 0x2D: 0x11, 0x1F: 0x12, 0x23: 0x13, 0x0C: 0x14, 0x0F: 0x15,
        0x01: 0x16, 0x11: 0x17, 0x20: 0x18, 0x09: 0x19, 0x0D: 0x1A, 0x07: 0x1B,
        0x10: 0x1C, 0x06: 0x1D,
        0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x17: 0x22, 0x16: 0x23,
        0x1A: 0x24, 0x1C: 0x25, 0x19: 0x26, 0x1D: 0x27,
        0x24: 0x28, 0x35: 0x29, 0x33: 0x2A, 0x30: 0x2B, 0x31: 0x2C,
        0x1B: 0x2D, 0x18: 0x2E, 0x21: 0x2F, 0x1E: 0x30, 0x2A: 0x31,
        0x29: 0x33, 0x27: 0x34, 0x32: 0x35, 0x2B: 0x36, 0x2F: 0x37, 0x2C: 0x38,
        0x39: 0x39,
        0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F,
        0x62: 0x40, 0x64: 0x41, 0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,
        0x73: 0x4A, 0x74: 0x4B, 0x75: 0x4C, 0x77: 0x4D, 0x79: 0x4E,
        0x7C: 0x4F, 0x7B: 0x50, 0x7D: 0x51, 0x7E: 0x52,
        0x47: 0x53, 0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,
        0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E,
        0x59: 0x5F, 0x5B: 0x60, 0x5C: 0x61, 0x52: 0x62, 0x41: 0x63, 0x0A: 0x64,
        0x51: 0x67
    ]
}

public struct VirtualKeyboardTracker: Equatable, Sendable {
    public private(set) var heldScancodes: Set<UInt16> = []
    private var activeUsages: [UInt8] = []
    private var lastEmittedState: KeyboardReportState = .neutral

    public init() {}

    public var hasHeldKeys: Bool {
        !heldScancodes.isEmpty || !activeUsages.isEmpty || lastEmittedState != .neutral
    }

    public func isHeldOnVirtualKeyboard(_ scancode: UInt16) -> Bool {
        heldScancodes.contains(scancode)
    }

    public mutating func press(scancode: UInt16, modifiers: KeyModifiers) -> KeyboardReportState? {
        if KeyboardReport.hidModifierBit(forMacScancode: scancode) != nil {
            heldScancodes.insert(scancode)
            let heldBits = heldModifierBits
            let reportModifiers = heldBits | KeyboardReport.transientModifierBits(for: modifiers, heldBits: heldBits)
            return recordEmitted(KeyboardReportState(modifiers: reportModifiers, usages: activeUsages))
        }
        guard let usage = KeyboardReport.hidUsage(forMacScancode: scancode) else {
            return nil
        }
        heldScancodes.insert(scancode)
        if !activeUsages.contains(usage), activeUsages.count < KeyboardReportState.maxSimultaneousKeys {
            activeUsages.append(usage)
        }
        let heldBits = KeyboardReport.heldModifierBits(heldModifierBits, in: modifiers)
        let reportModifiers = heldBits | KeyboardReport.transientModifierBits(for: modifiers, heldBits: heldBits)
        return recordEmitted(KeyboardReportState(modifiers: reportModifiers, usages: activeUsages))
    }

    public mutating func release(scancode: UInt16, modifiers: KeyModifiers) -> KeyboardReportState? {
        guard heldScancodes.remove(scancode) != nil else {
            return nil
        }
        if KeyboardReport.hidModifierBit(forMacScancode: scancode) == nil,
           let usage = KeyboardReport.hidUsage(forMacScancode: scancode) {
            activeUsages.removeAll { $0 == usage }
        }
        let heldBits = heldModifierBits
        let remainingModifiers = modifiers.subtracting(KeyboardReport.modifierFamily(forMacScancode: scancode))
        let transientBits = activeUsages.isEmpty && heldBits == 0
            ? 0
            : KeyboardReport.transientModifierBits(for: remainingModifiers, heldBits: heldBits)
        return recordEmitted(KeyboardReportState(modifiers: heldBits | transientBits, usages: activeUsages))
    }

    public mutating func beginKeystroke(_ state: KeyboardReportState) {
        heldScancodes.removeAll()
        activeUsages.removeAll()
        lastEmittedState = state
    }

    public mutating func endKeystroke() {
        heldScancodes.removeAll()
        activeUsages.removeAll()
        lastEmittedState = .neutral
    }

    public mutating func releaseAll() -> KeyboardReportState? {
        guard hasHeldKeys else {
            return nil
        }
        heldScancodes.removeAll()
        activeUsages.removeAll()
        lastEmittedState = .neutral
        return .neutral
    }

    private var heldModifierBits: UInt8 {
        heldScancodes.reduce(UInt8(0)) { bits, scancode in
            bits | (KeyboardReport.hidModifierBit(forMacScancode: scancode) ?? 0)
        }
    }

    private mutating func recordEmitted(_ state: KeyboardReportState) -> KeyboardReportState {
        lastEmittedState = state
        return state
    }
}
