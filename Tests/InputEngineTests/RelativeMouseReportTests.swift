import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import InputEngine

#if os(macOS)
    import CoreGraphics
#endif

@Suite("Virtual relative mouse report and injection fallback")
struct RelativeMouseReportTests {
    @Test("HID descriptor exposes three buttons and signed 16-bit relative X and Y axes")
    func descriptorMatchesEncodedReport() throws {
        let fields = try MouseHIDReader.fields(of: RelativeMouseReport.descriptor)
        #expect(fields.map(\.usage) == [0x90001, 0x90002, 0x90003, 0x10030, 0x10031])
        #expect(fields.map(\.size) == [1, 1, 1, 16, 16])
        #expect(fields.map(\.isSigned) == [false, false, false, true, true])
        #expect(fields.map(\.isRelative) == [false, false, false, true, true])

        let report = RelativeMouseReport.encode(RelativeMouseState(deltaX: -1234, deltaY: 32767))
        #expect(report.count == RelativeMouseReport.reportByteCount)
        let values = Dictionary(uniqueKeysWithValues: fields.map { ($0.usage, $0.value(in: report)) })
        #expect(values == [0x90001: 0, 0x90002: 0, 0x90003: 0, 0x10030: -1234, 0x10031: 32767])

        let clickReport = RelativeMouseReport.encode(RelativeMouseState(buttons: RelativeMouseState.leftButtonMask))
        let clickValues = Dictionary(uniqueKeysWithValues: fields.map { ($0.usage, $0.value(in: clickReport)) })
        #expect(clickValues == [0x90001: 1, 0x90002: 0, 0x90003: 0, 0x10030: 0, 0x10031: 0])
    }

    @Test("Encode and decode form a retract across boundary and seeded values")
    func encodeDecodeLaws() {
        let boundaries: [RelativeMouseState] = [
            .neutral,
            RelativeMouseState(buttons: RelativeMouseState.leftButtonMask),
            RelativeMouseState(buttons: RelativeMouseState.validButtonMask, deltaX: 1, deltaY: -1),
            RelativeMouseState(deltaX: 1, deltaY: -1),
            RelativeMouseState(deltaX: -32767, deltaY: 32767),
            RelativeMouseState(deltaX: Int16.min, deltaY: Int16.max),
            RelativeMouseState.clamped(deltaX: Int.min, deltaY: Int.max)
        ]
        for state in boundaries {
            #expect(RelativeMouseReport.decode(RelativeMouseReport.encode(state)) == state)
        }
        #expect(RelativeMouseState(deltaX: Int16.min, deltaY: 0).deltaX == -32767)
        #expect(RelativeMouseState.clamped(deltaX: -999_999, deltaY: 999_999) == RelativeMouseState(
            deltaX: -32767, deltaY: 32767
        ))

        var rng: UInt64 = 0x2026_1230_5678_9ABC
        for _ in 0 ..< 200 {
            rng = rng &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let buttons = UInt8(truncatingIfNeeded: rng >> 48) & RelativeMouseState.validButtonMask
            let dx = Int16(truncatingIfNeeded: rng >> 32)
            let dy = Int16(truncatingIfNeeded: rng >> 16)
            let state = RelativeMouseState(buttons: buttons, deltaX: dx, deltaY: dy)
            #expect(RelativeMouseReport.decode(RelativeMouseReport.encode(state)) == state)
        }

        #expect(RelativeMouseReport.decode(Data([1, 0, 0, 0, 0])) == nil)
        #expect(RelativeMouseReport.decode(Data([2, 0, 0, 0, 0, 0])) == nil)
        #expect(RelativeMouseReport.decode(Data([1, 0x08, 0, 0, 0, 0])) == nil)
        #expect(RelativeMouseReport.decode(Data([1, 0xFF, 0, 0, 0, 0])) == nil)
        #expect(RelativeMouseReport.decode(Data([1, 0, 0x00, 0x80, 0, 0])) == nil)
        #expect(RelativeMouseReport.decode(Data([1, 0, 0, 0, 0x00, 0x80])) == nil)
    }

    @Test("Unmodified buttonless turns use virtual HID; held buttons, modifiers, and errors fall back to CGEvent")
    func injectorRoutingAndFallback() throws {
        #if os(macOS)
            struct FallbackRecord: Equatable {
                let type: CGEventType
                let dx: Int64
                let dy: Int64
            }
            let mouse = RecordedMousePort()
            let fallbackEvents = Mutex<[FallbackRecord]>([])
            let injector = CGEventInjector(virtualMouse: mouse) { event in
                let record = FallbackRecord(
                    type: event.type,
                    dx: event.getIntegerValueField(.mouseEventDeltaX),
                    dy: event.getIntegerValueField(.mouseEventDeltaY)
                )
                fallbackEvents.withLock { $0.append(record) }
            }
            let place = GlobalPointerPoint(x: 300, y: 200)

            try injector.inject(.game(.turn(MouseTurn(
                deltaX: 12, deltaY: -7, place: place, button: nil, modifiers: []
            ))))
            #expect(mouse.reports == [RelativeMouseReport.encode(RelativeMouseState(deltaX: 12, deltaY: -7))])
            let initialFallbacks = fallbackEvents.withLock { $0 }
            #expect(initialFallbacks.isEmpty)

            try injector.inject(.game(.turn(MouseTurn(
                deltaX: 6, deltaY: -2, place: place, button: .left, modifiers: []
            ))))
            #expect(mouse.reports.count == 1)
            #expect(fallbackEvents.withLock { $0 } == [FallbackRecord(type: .leftMouseDragged, dx: 6, dy: -2)])

            try injector.inject(.game(.turn(MouseTurn(
                deltaX: 5, deltaY: 3, place: place, button: nil, modifiers: .shift
            ))))
            #expect(mouse.reports.count == 1)
            #expect(fallbackEvents.withLock { $0.last } == FallbackRecord(type: .mouseMoved, dx: 5, dy: 3))

            mouse.failNext()
            try injector.inject(.game(.turn(MouseTurn(
                deltaX: -4, deltaY: 9, place: place, button: nil, modifiers: []
            ))))
            #expect(fallbackEvents.withLock { $0.last } == FallbackRecord(type: .mouseMoved, dx: -4, dy: 9))
        #endif
    }

    @Test("Session end and revoked Accessibility close the virtual mouse port")
    func lifecycleDisconnectsVirtualMouse() async throws {
        #if os(macOS)
            let mouse = RecordedMousePort()
            let mac = GameMac()
            let engine = try await GameMac.engine(
                injector: CGEventInjector(virtualMouse: mouse) { _ in },
                mac: mac
            )
            try await GameMac.send(.gameMouse(.turn(deltaX: 4, deltaY: -2)), to: engine)
            let closesBeforeEnd = mouse.closeCount
            #expect(mouse.reports.count == 1)

            await engine.endSession(GameMac.session, reason: .disconnect)
            #expect(mouse.closeCount == closesBeforeEnd + 1)

            let mouseTwo = RecordedMousePort()
            let macTwo = GameMac()
            let engineTwo = try await GameMac.engine(
                injector: CGEventInjector(virtualMouse: mouseTwo) { _ in },
                mac: macTwo
            )
            try await GameMac.send(.gameMouse(.turn(deltaX: 2, deltaY: 1)), to: engineTwo)
            let closesBeforeRevoke = mouseTwo.closeCount
            macTwo.trusted.withLock { $0 = false }
            await engineTwo.releaseAllInputs(reason: .permissionRevoked)
            #expect(mouseTwo.closeCount == closesBeforeRevoke + 1)
        #endif
    }
}

private final class RecordedMousePort: VirtualMousePort {
    private struct State {
        var reports: [Data] = []
        var closeCount = 0
        var failNext = false
    }

    private let state = Mutex(State())

    var reports: [Data] { state.withLock(\.reports) }
    var closeCount: Int { state.withLock(\.closeCount) }

    func failNext() { state.withLock { $0.failNext = true } }

    func send(_ report: Data) throws(InputEngineError) {
        let shouldFail = state.withLock { state -> Bool in
            if state.failNext {
                state.failNext = false
                return true
            }
            state.reports.append(report)
            return false
        }
        if shouldFail { throw .eventCreationFailed("simulated mouse port failure") }
    }

    func close() { state.withLock { $0.closeCount += 1 } }
}

private enum MouseHIDReader {
    struct Field {
        let usage: Int
        let bit: Int
        let size: Int
        let isSigned: Bool
        let isRelative: Bool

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
                let isConst = (value & 0x01) != 0
                let isRelative = (value & 0x04) != 0
                if !isConst {
                    fields += zip(usages, stride(from: bit, to: bit + size * count, by: size)).map { usage, place in
                        Field(usage: usage, bit: place, size: size, isSigned: lowest < 0, isRelative: isRelative)
                    }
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
