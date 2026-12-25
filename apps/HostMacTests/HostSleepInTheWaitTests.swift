import Foundation
import Testing
@testable import VetroHost

@Suite("A sleep in the wait after a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostSleepInTheWaitTests {
    private static let endOfTheSleepNotice = Duration.seconds(30)

    @Test(
        "When the Mac goes to sleep, it locks at once, also after a touch [control:session-end-sleep-notice]",
        arguments: SessionEndAction.allCases, [true, false]
    )
    func sleepOfTheMacLocksAtOnce(choice: SessionEndAction, isSessionOpen: Bool) async throws {
        let mac = try await EndingMac.start(choice)
        mac.port.change { $0.quiet = .zero }
        let phone = try await mac.connect()
        if !isSessionOpen {
            await phone.close()
            try await waitForMac { mac.controller.activeSessionID == nil }
        }

        await mac.sleep.macWillSleep()

        let results: [SessionEndAction: String] = [.lock: "done", .sleep: "locked_sleep_later"]
        #expect(mac.controller.activeSessionID == nil)
        #expect(mac.port.calls == (choice == .nothing ? [] : [.lock]))
        #expect(mac.entries.map(\.result) == results[choice].map { [$0] } ?? [])
        #expect((mac.controller.power.unfinishedEnd != nil) == (choice == .sleep))
        let timers = [Self.endOfTheSleepNotice] + (choice == .sleep ? [.seconds(60)] : [])
        try await waitForMac { mac.clock.pendingDeadlines.sorted() == timers }
        await phone.close()
        await mac.stop()
    }

    @Test("A lock that fails before the sleep keeps the wait for after the wake [control:session-end-notice-no-lock]")
    func failedLockBeforeTheSleepKeepsTheWait() async throws {
        let mac = try await EndingMac.start(.lock)
        mac.port.change { $0.isLockable = false }
        try await mac.connect().close()
        try await mac.waitForTimer()
        let notice = Task { await mac.sleep.macWillSleep() }
        for tick in [500, 1000] {
            let timers = [.milliseconds(tick), Self.endOfTheSleepNotice]
            try await waitForMac { mac.clock.pendingDeadlines.sorted() == timers }
            mac.clock.advance(by: .milliseconds(500))
        }
        await notice.value
        #expect(mac.port.calls == [.lock])
        #expect(mac.entries.map(\.result) == ["lock_failed"])

        mac.port.change { $0.isLockable = true }
        try await waitForMac { mac.clock.pendingDeadlines.sorted() == [Self.endOfTheSleepNotice, .seconds(61)] }
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.map(\.result) == ["lock_failed", "done"] }
        #expect(mac.port.calls == [.lock, .lock])
        await mac.stop()
    }
}
