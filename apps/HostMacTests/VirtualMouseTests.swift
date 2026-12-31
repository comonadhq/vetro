import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
@testable import VetroHost

@Suite("A virtual pointer belongs to one active session")
struct VirtualMouseTests {
    private let neutral = RelativeMouseReport.encode(.neutral)
    private let move = RelativeMouseReport.encode(RelativeMouseState(deltaX: 8, deltaY: -4))
    private let secondMove = RelativeMouseReport.encode(RelativeMouseState(deltaX: 2, deltaY: 1))

    @Test("Idle reports make no device and close cancels cleanly")
    func lifecycle() throws {
        let device = RecordedMouse()
        let port = HostMousePort { device }
        try port.send(neutral)
        #expect(device.reports.isEmpty)
        try port.send(move)
        try port.send(secondMove)
        port.close()
        port.close()
        #expect(device.reports == [neutral, move, secondMove, nil])
    }

    @Test("Malformed reports and creation or delivery errors never leave a stuck virtual mouse")
    func failures() throws {
        let missing = HostMousePort { nil }
        #expect(throws: InputEngineError.self) { try missing.send(move) }

        let device = RecordedMouse()
        let port = HostMousePort { device }
        #expect(throws: InputEngineError.self) { try port.send(Data([1, 2])) }
        #expect(device.reports.isEmpty)

        try port.send(move)
        device.failNext()
        #expect(throws: InputEngineError.self) { try port.send(move) }
        try port.send(neutral)
        #expect(device.reports == [neutral, move, move, nil])
    }

    @Test("Close sends neutral before cancel when a mouse button is held")
    func closeReleasesHeldButtonBeforeCancel() throws {
        let leftDown = RelativeMouseReport.encode(RelativeMouseState(buttons: RelativeMouseState.leftButtonMask))
        let device = RecordedMouse()
        let port = HostMousePort { device }
        try port.send(leftDown)
        port.close()
        #expect(device.reports == [neutral, leftDown, neutral, nil])
    }
}

private final class RecordedMouse: MouseConnection, Sendable {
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
