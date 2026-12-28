import CoreProtocol
import Foundation
import Testing
@testable import InputEngine

@Suite("The report of the virtual controller")
struct GamepadReportTests {
    @Test("A missing controller cannot silently accept presses")
    func missingPort() throws {
        #if os(macOS)
            let injector = CGEventInjector()
            #expect(throws: InputEngineError.self) {
                try injector.inject(.game(.gamepad(GamepadState(buttons: .a))))
            }
            try injector.inject(.game(.gamepad(.neutral)))
        #endif
    }

    @Test("A game that reads the descriptor finds each input in the report [control:gamepad-report]")
    func descriptorFindsEachInput() throws {
        let fields = try HIDReader.fields(of: GamepadReport.descriptor)
        let names = fields.map(\.usage)
        #expect(names == [0x10030, 0x10031, 0x10032, 0x10035, 0x90007, 0x90008]
            + [0x10090, 0x10091, 0x10092, 0x10093]
            + (1 ... 6).map { 0x90000 + $0 } + [0x90009, 0x9000A]
            + [0xC0204, 0xC0209, 0xC0223])

        let buttons: [(GamepadButtons, Int)] = [
            (.up, 0x10090), (.down, 0x10091), (.right, 0x10092), (.left, 0x10093),
            (.a, 0x90001), (.b, 0x90002), (.x, 0x90003), (.y, 0x90004),
            (.leftShoulder, 0x90005), (.rightShoulder, 0x90006), (.leftStick, 0x90009), (.rightStick, 0x9000A),
            (.menu, 0xC0204), (.options, 0xC0209)
        ]
        for (button, usage) in buttons {
            #expect(values(GamepadState(buttons: button), fields) == [usage: 1])
        }
        #expect(values(.neutral, fields).isEmpty)
        #expect(values(GamepadState(
            leftStick: GamepadStick(x: 1, y: -2),
            rightStick: GamepadStick(x: 32767, y: -32767),
            leftTrigger: 4,
            rightTrigger: 255,
            buttons: buttons.reduce(into: []) { $0.formUnion($1.0) }
        ), fields) == Dictionary(uniqueKeysWithValues: buttons.map { ($0.1, 1) }).merging([
            0x10030: 1, 0x10031: -2, 0x10032: 32767, 0x10035: -32767, 0x90007: 4, 0x90008: 255
        ]) { $1 })
    }

    @Test("Each report has the full state, and the last one of a Session is neutral [control:gamepad-port]")
    func eachEndSendsANeutralReport() async throws {
        #if os(macOS)
            let device = GamepadDevice()
            let engine = try await GameMac.engine(injector: CGEventInjector(gamepad: device), mac: GameMac())
            var states = [GamepadState(rightTrigger: 9, buttons: [.a, .x]), GamepadState(rightTrigger: 9)]
            for state in states {
                try await GameMac.send(.gamepad(state), to: engine)
            }
            #expect(await engine.hasHeldInputs)
            await engine.endSession(GameMac.session, reason: .disconnect)
            states.append(.neutral)
            #expect(device.reports == states.map(GamepadReport.encode))
            #expect(device.isClosed)
            #expect(device.reports.last == Data([1] + [UInt8](repeating: 0, count: 12)))
            #expect(await engine.hasHeldInputs == false)
        #endif
    }

    @Test("Loss of Accessibility disconnects a held controller without waiting for permission to return")
    func revokedPermission() async throws {
        #if os(macOS)
            let device = GamepadDevice()
            let mac = GameMac()
            let engine = try await GameMac.engine(injector: CGEventInjector(gamepad: device), mac: mac)
            try await GameMac.send(.gamepad(GamepadState(buttons: .x)), to: engine)
            mac.trusted.withLock { $0 = false }
            await engine.releaseAllInputs(reason: .permissionRevoked)
            #expect(device.isClosed)
        #endif
    }

    private func values(_ state: GamepadState, _ fields: [HIDReader.Field]) -> [Int: Int] {
        let report = GamepadReport.encode(state)
        return Dictionary(uniqueKeysWithValues: fields.map { ($0.usage, $0.value(in: report)) })
            .filter { $0.value != 0 }
    }
}

private enum HIDReader {
    struct Field {
        let usage: Int
        let bit: Int
        let size: Int
        let isSigned: Bool

        func value(in report: Data) -> Int {
            let value = (0 ..< size).reduce(0) { value, index in
                let place = bit + index
                return value | (Int(report[place / 8] >> (place % 8)) & 1) << index
            }
            return isSigned && value >= 1 << (size - 1) ? value - 1 << size : value
        }
    }

    static func fields(of descriptor: Data) throws -> [Field] {
        var fields: [Field] = []
        var page = 0, size = 0, count = 0, lowest = 0, bit = 0
        var usages: [Int] = []
        var index = 0
        while index < descriptor.count {
            let head = descriptor[index]
            let length = Int(head & 3)
            let bytes = descriptor[(index + 1) ..< (index + 1 + length)]
            let value = bytes.reversed().reduce(0) { $0 << 8 | Int($1) }
            index += 1 + length
            switch head & 0xFC {
            case 0x04: page = value << 16
            case 0x14: lowest = length > 1 && value >= 1 << (length * 8 - 1) ? -1 : 0
            case 0x74: size = value
            case 0x94: count = value
            case 0x84: bit = 8
            case 0x08, 0x18: usages.append(page + value)
            case 0x28: usages += try (#require(usages.last) + 1) ... (page + value)
            case 0x80:
                fields += zip(usages, stride(from: bit, to: bit + size * count, by: size)).map { usage, place in
                    Field(usage: usage, bit: place, size: size, isSigned: lowest < 0)
                }
                bit += size * count
                usages = []
            case 0xA0, 0xC0: usages = []
            default: break
            }
        }
        return fields
    }
}
