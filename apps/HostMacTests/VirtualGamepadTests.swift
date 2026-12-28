import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
@testable import VetroHost

@Suite("A virtual controller belongs to one active session")
struct VirtualGamepadTests {
    private let neutral = GamepadReport.encode(.neutral)
    private let down = GamepadReport.encode(GamepadState(buttons: [.a, .x]))

    @Test("Idle reports make no device. A held controller returns to rest before it disconnects")
    func lifecycle() throws {
        let device = RecordedController()
        let port = HostGamepadPort { device }
        try port.send(neutral)
        #expect(device.reports.isEmpty)
        try port.send(down)
        port.close()
        port.close()
        #expect(device.reports == [neutral, down, neutral, nil])
    }

    @Test("Creation and report errors never turn into key presses or a stuck device")
    func failures() throws {
        let missing = HostGamepadPort { nil }
        #expect(throws: InputEngineError.self) { try missing.send(down) }
        let device = RecordedController()
        let port = HostGamepadPort { device }
        #expect(throws: InputEngineError.self) { try port.send(Data([1, 2])) }
        #expect(device.reports.isEmpty)
        try port.send(down)
        device.failNext()
        #expect(throws: InputEngineError.self) { try port.send(neutral) }
        try port.send(neutral)
        #expect(device.reports == [neutral, down, neutral, nil])
    }
}

private final class RecordedController: GamepadConnection, Sendable {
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
