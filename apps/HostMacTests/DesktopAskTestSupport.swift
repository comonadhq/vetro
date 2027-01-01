import Commander
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    nonisolated static let shortWaits = DesktopWaits(
        app: { try await Task.sleep(for: $0 / 50) },
        watch: { try await Task.sleep(for: $0 / 10) }
    )

    func waitUntil(
        _ condition: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(4)) }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    func duringPause(_ number: Int, of desktop: DesktopAsk, _ act: @escaping @Sendable () async -> Void) {
        let pauses = Mutex(0)
        desktop.waits.app = { length in
            let pause = pauses.withLock { count in
                count += 1
                return count
            }
            if pause == number { await act() }
            try await Self.shortWaits.app(length)
        }
    }

    func turnsSwitchesOn() {
        windows.state.withLock { state in
            state.afterPress = { [windows] in windows.edit("AXCheckBox") { $0.number = 1 } }
        }
    }

    func skipPause(
        after words: String, in desktop: DesktopAsk, by length: Duration = SpeechPause.unfinished.duration
    ) async throws {
        try await waitUntil { desktop.talk.heard == words }
        let start = ContinuousClock.now - length
        (desktop.talk.lastHeard, desktop.talk.changedAt) = (start, min(desktop.talk.changedAt, start))
    }
}
