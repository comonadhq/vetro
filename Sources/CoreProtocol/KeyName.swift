public enum KeyName: Hashable, Sendable {
    case position
    case usLabel

    public init(drawnKey scancode: UInt16) {
        self = USKeyLabel(scancode: scancode) == nil ? .position : .usLabel
    }
}

public struct USKeyLabel: Hashable, Sendable {
    public let plain: UnicodeScalar
    public let shifted: UnicodeScalar

    public var isDigit: Bool {
        ("0" ... "9").contains(plain)
    }

    public var isLetter: Bool {
        ("a" ... "z").contains(plain)
    }

    public static let scancodes: [UInt16] = [
        0x32, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D, 0x1B, 0x18,
        0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x10, 0x20, 0x22, 0x1F, 0x23, 0x21, 0x1E, 0x2A,
        0x00, 0x01, 0x02, 0x03, 0x05, 0x04, 0x26, 0x28, 0x25, 0x29, 0x27,
        0x06, 0x07, 0x08, 0x09, 0x0B, 0x2D, 0x2E, 0x2B, 0x2F, 0x2C
    ]

    private static let labels = Dictionary(uniqueKeysWithValues: zip(scancodes, zip(
        #"`1234567890-=qwertyuiop[]\asdfghjkl;'zxcvbnm,./"#.unicodeScalars,
        #"~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:"ZXCVBNM<>?"#.unicodeScalars
    ).map(Self.init)))

    private init(plain: UnicodeScalar, shifted: UnicodeScalar) {
        self.plain = plain
        self.shifted = shifted
    }

    public init?(scancode: UInt16) {
        guard let label = Self.labels[scancode] else {
            return nil
        }
        self = label
    }
}
