import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
@testable import VetroHost

@Suite("A virtual keyboard releases held keys with an all-zero report on close")
struct VirtualKeyboardTests {
    private let neutral = KeyboardReport.encode(.neutral)
    private let pressA = KeyboardReport.encode(KeyboardReportState(modifiers: 0, usages: [0x04]))
    private let pressShiftA = KeyboardReport.encode(KeyboardReportState(modifiers: 0x02, usages: [0x04]))

    @Test("Idle reports make no device and close sends neutral before cancel when a key is held")
    func lifecycle() throws {
        let device = RecordedKeyboard()
        let port = HostKeyboardPort { device }
        try port.send(neutral)
        #expect(device.reports.isEmpty)
        try port.send(pressA)
        try port.send(pressShiftA)
        port.close()
        port.close()
        #expect(device.reports == [neutral, pressA, pressShiftA, neutral, nil])
    }

    @Test("Malformed reports and creation or delivery errors never leave a stuck virtual keyboard")
    func failures() throws {
        let missing = HostKeyboardPort { nil }
        #expect(throws: InputEngineError.self) { try missing.send(pressA) }

        let device = RecordedKeyboard()
        let port = HostKeyboardPort { device }
        #expect(throws: InputEngineError.self) { try port.send(Data([1, 2])) }
        #expect(device.reports.isEmpty)

        try port.send(pressA)
        device.failNext()
        #expect(throws: InputEngineError.self) { try port.send(pressShiftA) }
        try port.send(neutral)
        #expect(device.reports == [neutral, pressA, pressShiftA, neutral, nil])
    }
}

private final class RecordedKeyboard: KeyboardConnection, Sendable {
    private let log = Mutex<[Data?]>([])
    private let fails = Mutex(false)
    var reports: [Data?] { log.withLock { $0 } }

    func failNext() { fails.withLock { $0 = true } }

    func post(_ report: Data) -> Bool {
        log.withLock { $0.append(report) }
        return fails.withLock {
            defer { $0 = false }
            return !$0
        }
    }

    func cancel() { log.withLock { $0.append(nil) } }
}
