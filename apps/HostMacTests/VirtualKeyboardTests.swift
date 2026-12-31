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
        #expect(device.events.isEmpty)
        try port.send(pressA)
        try port.send(pressShiftA)
        port.close()
        port.close()
        #expect(device.events == [
            .waitReady,
            .report(neutral),
            .report(pressA),
            .report(pressShiftA),
            .report(neutral),
            .cancel
        ])
    }

    @Test("Prepare attaches once before first report so initial keystrokes are never dropped")
    func preparePrewarmsBeforeFirstReport() throws {
        let device = RecordedKeyboard()
        let port = HostKeyboardPort { device }
        port.prepare()
        port.prepare()
        try port.send(pressA)
        try port.send(neutral)
        #expect(device.events == [.waitReady, .report(neutral), .report(pressA), .report(neutral)])
    }

    @Test("Malformed reports and creation or delivery errors never leave a stuck virtual keyboard")
    func failures() throws {
        let missing = HostKeyboardPort { nil }
        #expect(throws: InputEngineError.self) { try missing.send(pressA) }

        let device = RecordedKeyboard()
        let port = HostKeyboardPort { device }
        #expect(throws: InputEngineError.self) { try port.send(Data([1, 2])) }
        #expect(device.events.isEmpty)

        try port.send(pressA)
        device.failNext()
        #expect(throws: InputEngineError.self) { try port.send(pressShiftA) }
        try port.send(neutral)
        #expect(device.events == [
            .waitReady,
            .report(neutral),
            .report(pressA),
            .report(pressShiftA),
            .report(neutral),
            .cancel
        ])
    }

    @Test("Readiness timeout cancels unopened device without posting and allows retry")
    func readinessTimeoutCancelsAndRetries() throws {
        let unopenedPrepare = RecordedKeyboard(isReady: false)
        let unopenedSend = RecordedKeyboard(isReady: false)
        let readyRetry = RecordedKeyboard(isReady: true)
        let queue = Mutex<[RecordedKeyboard]>([unopenedPrepare, unopenedSend, readyRetry])
        let port = HostKeyboardPort {
            queue.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        }

        port.prepare()
        #expect(unopenedPrepare.events == [.waitReady, .cancel])

        #expect(throws: InputEngineError.self) { try port.send(pressA) }
        #expect(unopenedSend.events == [.waitReady, .cancel])

        try port.send(pressA)
        try port.send(neutral)
        #expect(readyRetry.events == [.waitReady, .report(neutral), .report(pressA), .report(neutral)])
    }

    @Test("Close racing with prepare cancels the late device without attaching or posting")
    func closeDuringPrepareCancelsLateDevice() async {
        let enteredWait = Mutex(false)
        let releaseWait = DispatchSemaphore(value: 0)
        let device = RecordedKeyboard(isReady: true) {
            enteredWait.withLock { $0 = true }
            releaseWait.wait()
        }
        let port = HostKeyboardPort { device }
        let prepareTask = Task.detached { port.prepare() }
        while !enteredWait.withLock(\.self) {
            try? await Task.sleep(for: .milliseconds(2))
        }

        let closeTask = Task.detached { port.close() }
        try? await Task.sleep(for: .milliseconds(30))
        releaseWait.signal()
        await prepareTask.value
        await closeTask.value

        #expect(device.events == [.waitReady, .cancel])
    }
}

private final class RecordedKeyboard: KeyboardConnection, Sendable {
    enum Event: Equatable {
        case waitReady
        case report(Data)
        case cancel
    }

    private let log = Mutex<[Event]>([])
    private let fails = Mutex(false)
    private let isReady: Bool
    private let onWaitReady: (@Sendable () -> Void)?
    var events: [Event] { log.withLock { $0 } }

    init(isReady: Bool = true, onWaitReady: (@Sendable () -> Void)? = nil) {
        self.isReady = isReady
        self.onWaitReady = onWaitReady
    }

    func failNext() { fails.withLock { $0 = true } }

    func waitUntilReady() -> Bool {
        log.withLock { $0.append(.waitReady) }
        onWaitReady?()
        return isReady
    }

    func post(_ report: Data) -> Bool {
        log.withLock { $0.append(.report(report)) }
        return fails.withLock {
            defer { $0 = false }
            return !$0
        }
    }

    func cancel() { log.withLock { $0.append(.cancel) } }
}
