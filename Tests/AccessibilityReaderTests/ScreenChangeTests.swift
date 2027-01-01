import CoreProtocol
import Testing
@testable import AccessibilityReader

extension ScreenReaderTests {
    @Test("An uncovered control in another window loses its approval even without the title")
    func newWindowAfterReview() async throws {
        let app = FakeJobWindows([.window("First", [.button("Preview").placed(x: 20, y: 20)])])
        let look = try #require(await read(app))
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .press))
        app.open(.window("Second", [.button("Back").placed(x: 410, y: 320)]))
        #expect(press.refusal() == .changed)
        #expect(app.pressed.isEmpty)
    }

    @Test("A field that ignores an insertion leaves the result unconfirmed without reading its value")
    func unchangedTextField() async throws {
        let app = FakeJobWindows([.window("Letter", [FakePart(role: "AXTextField", title: "Search")])])
        app.state.withLock { $0.acceptsText = false }
        let look = try #require(await read(app))
        let reader = AccessibilityReader(port: app)
        let press = try #require(await ready(reader, look, 0, .type("Café 🍏")))
        #expect(press.perform() == .unconfirmed)
        #expect(app.state.withLock { $0.typed.isEmpty && !$0.rolesOfReadTexts.contains("AXTextField") })
        #expect(app.pressed.isEmpty)
    }

    @Test("A switch must reach the requested state on the original control after a single press")
    func verifySwitch() async throws {
        for change in [false, true] {
            let app = FakeJobWindows([.window("Letter", [.box("Attach", 0)])])
            let reader = AccessibilityReader(port: app)
            let look = try #require(await read(app))
            let press = try #require(await ready(reader, look, 0, .turnOn))
            if change {
                app.state.withLock {
                    $0.afterPress = { [weak app] in app?.edit("AXCheckBox") { $0.number = 1 } }
                }
            }
            #expect(press.perform() == (change ? .done : .unconfirmed))
            #expect(app.pressed == ["Attach"])
        }
    }

    @Test("Later switch updates are read back without a second press or a read after cancellation")
    func delayedSwitch() async throws {
        let app = FakeJobWindows([.window("Letter", [.box("Attach", 1)])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .turnOff))
        let first = press.perform()
        #expect(first == .unconfirmed)
        app.edit("AXCheckBox") { $0.number = 0 }
        #expect(await press.confirmSwitch(first, pause: { _ in }, while: { false }) == .unconfirmed)
        #expect(await press.confirmSwitch(first, pause: { _ in }, while: { true }) == .done)
        app.edit("AXCheckBox") { $0.title = "Archive" }
        #expect(await press.confirmSwitch(first, pause: { _ in }, while: { true }) == .unconfirmed)
        #expect(app.pressed == ["Attach"])
    }
}
