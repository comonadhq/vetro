import Foundation

enum BlackScreensOrder: Equatable, Sendable {
    case show
    case leaveOut(UInt32?)
}

struct BlackScreensOrders: Equatable, Sendable {
    static let show = Data([showByte])

    private static let showByte = UInt8(ascii: "+")
    private static let leaveOutByte = UInt8(ascii: "-")
    private static let endByte = UInt8(ascii: "\n")

    private var number: String?

    static func leaveOut(_ displayID: UInt32?) -> Data {
        Data([leaveOutByte]) + Data(String(displayID ?? 0).utf8) + Data([endByte])
    }

    mutating func take(_ bytes: Data) -> [BlackScreensOrder] {
        bytes.compactMap { take($0) }
    }

    private mutating func take(_ byte: UInt8) -> BlackScreensOrder? {
        guard let number else {
            self.number = byte == Self.leaveOutByte ? "" : nil
            return byte == Self.showByte ? .show : nil
        }
        guard byte == Self.endByte else {
            self.number = number + String(UnicodeScalar(byte))
            return nil
        }
        self.number = nil
        return UInt32(number).map { .leaveOut($0 == 0 ? nil : $0) }
    }
}
