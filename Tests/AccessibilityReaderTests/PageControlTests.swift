import CoreProtocol
import Synchronization
import Testing
@testable import AccessibilityReader

struct PageControlTests {
    @Test("A delayed web area can appear after two seconds without exposing a toolbar as the result")
    func delayedWebArea() async throws {
        let app = FakeJobWindows([.window("Board")])
        let browser = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.board"), name: "Board"),
            opensWebPages: false
        )
        let waited = Mutex(Duration.zero)
        let reader = AccessibilityReader(port: app, pause: { time in waited.withLock { $0 += time } })
        app.state.withLock { state in
            state.pageAccess = PageAccess(enabled: { false }, change: { [weak app] active in
                guard let app else { return false }
                if active {
                    app.state.withLock { inner in
                        inner.beforeScreenPart = { [weak app] in
                            guard let app, waited.withLock({ $0 > .seconds(2) }) else { return }
                            app.state.withLock { $0.beforeScreenPart = nil }
                            let page = FakePart(role: "AXWebArea", parts: [.button("Next").placed(x: 140, y: 300)])
                            app.changeFirst([.window("Board", [.button("Next").placed(x: 60, y: 80), page])])
                        }
                    }
                }
                return true
            })
        }
        guard case let .read(look) = await reader.readScreen(browser, includeWindowTitle: true) else {
            Issue.record("Missing sample window")
            return
        }
        let page = try #require(await reader.pageControls(in: look, of: browser, while: { true }))
        guard case let .read(result) = await reader.readPage(page, while: { true }) else {
            Issue.record("Missed the delayed page")
            return
        }
        #expect(result.reading.controls.map(\.name) == ["Next"])
        #expect(result.reading.controls.first?.isMadeByPage == true)
        #expect(waited.withLock { $0 } < .seconds(4))
    }
}
