import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader

@Suite("Accessibility screen tree cache")
struct ScreenCacheTests {
    private func makeFront() throws -> FrontApp {
        try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
    }

    @Test("Cache reuses tree within 1.5 s and invalidates on input, TTL or change [prop:voice-ax-cache-fresh]")
    func cacheHitAndInvalidations() async throws {
        let windows = FakeJobWindows([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let idleAge = Mutex<Duration?>(.seconds(10))
        let reads = Mutex(0)
        windows.state.withLock { state in
            state.beforeScreenPart = { reads.withLock { $0 += 1 } }
        }
        let reader = AccessibilityReader(port: windows, inputIdleAge: { idleAge.withLock { $0 } })
        let front = try makeFront()

        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected initial cached read")
            return
        }
        let afterFirst = reads.withLock { $0 }
        #expect(afterFirst >= 2)

        windows.state.withLock { $0.now += .milliseconds(500) }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected cache hit")
            return
        }
        let afterHit = reads.withLock { $0 }
        #expect(afterHit == afterFirst + 1)

        idleAge.withLock { $0 = .milliseconds(100) }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected cache miss after input")
            return
        }
        let afterInput = reads.withLock { $0 }
        #expect(afterInput > afterHit + 1)

        idleAge.withLock { $0 = .seconds(10) }
        windows.state.withLock { $0.now += .milliseconds(1600) }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected cache miss after TTL")
            return
        }
        let afterTTL = reads.withLock { $0 }
        #expect(afterTTL > afterInput + 1)

        windows.show([.window("Changed", [.button("Save").placed(x: 100, y: 100)])])
        guard case let .read(fresh) = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected fresh read after window change")
            return
        }
        #expect(fresh.reading.controls.map(\.name) == ["Save"])
    }

    @Test("Input arriving mid-traversal prevents caching stale results and uses scan-start timestamp")
    func midTraversalInputAndRootChangeDiscardCache() async throws {
        let windows = FakeJobWindows([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let idleAge = Mutex<Duration?>(.seconds(10))
        let reads = Mutex(0)
        windows.state.withLock { state in
            state.readDuration = .milliseconds(100)
            state.beforeScreenPart = {
                let count = reads.withLock { value -> Int in
                    value += 1
                    return value
                }
                if count == 2 {
                    idleAge.withLock { $0 = .milliseconds(100) }
                }
            }
        }
        let reader = AccessibilityReader(port: windows, inputIdleAge: { idleAge.withLock { $0 } })
        let front = try makeFront()

        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected initial read")
            return
        }
        let afterMidInputScan = reads.withLock { $0 }

        windows.state.withLock { $0.now += .milliseconds(100) }
        idleAge.withLock { $0 = .milliseconds(200) }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected cache miss after mid-traversal input")
            return
        }
        let afterSecond = reads.withLock { $0 }
        #expect(afterSecond > afterMidInputScan + 1)

        windows.state.withLock { state in
            state.readDuration = .zero
            state.beforeScreenPart = {
                let count = reads.withLock { value -> Int in
                    value += 1
                    return value
                }
                if count == afterSecond + 2 {
                    windows.state.withLock { $0.parts[$0.windows[0]]?.title = "Mutated" }
                }
            }
        }
        idleAge.withLock { $0 = .seconds(10) }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected read during root mutation")
            return
        }
        let afterMutation = reads.withLock { $0 }
        windows.state.withLock { $0.beforeScreenPart = { reads.withLock { $0 += 1 } } }
        guard case .read = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected cache miss after mid-traversal root mutation")
            return
        }
        #expect(reads.withLock { $0 } > afterMutation + 1)
    }

    @Test("Input arriving during root validation before cache lookup forces a fresh read")
    func inputDuringRootValidationInvalidatesCacheLookup() async throws {
        let windows = FakeJobWindows([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let idleAge = Mutex<Duration?>(.seconds(10))
        let reader = AccessibilityReader(port: windows, inputIdleAge: { idleAge.withLock { $0 } })
        let front = try makeFront()

        guard case let .read(initial) = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected initial read")
            return
        }
        #expect(initial.reading.controls.map(\.name) == ["Preview"])

        let injected = Mutex(false)
        windows.state.withLock { state in
            state.now += .milliseconds(400)
            state.beforeScreenPart = {
                let shouldInject = injected.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldInject {
                    idleAge.withLock { $0 = .milliseconds(10) }
                    windows.edit("AXButton") { $0.title = "Details" }
                }
            }
        }
        guard case let .read(after) = await reader.readScreenCached(front, includeWindowTitle: true) else {
            Issue.record("Expected fresh read when input arrives during root validation")
            return
        }
        #expect(after.reading.controls.map(\.name) == ["Details"])
    }
}
