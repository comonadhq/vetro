import AppKit
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Return is Do It while the Ask bar has the keyboard", .serialized, .timeLimit(.minutes(1)))
struct DesktopReturnTests {
    private let suite = DesktopAskTests()

    private func openCard(_ request: String) async throws -> (mac: HostSessionController, window: NSWindow) {
        suite.turnsPages()
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let panel = mac.ask.services.panel
        NSApplication.shared.activate()
        panel.show(mac)
        let window = try #require(panel.window)
        window.makeKey()
        try await suite.waitUntil { window.isKeyWindow && panel.bar.isKey }
        let desktop = mac.ask.services.desktop
        desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        await desktop.take(utterance: request, on: mac)
        try #require(desktop.awaitsApproval, "\(desktop.phase)")
        window.makeFirstResponder(nil)
        return (mac, window)
    }

    private func pressReturn(in window: NSWindow, isHeld: Bool = false, source: Int64 = 0) throws {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true))
        event.flags = []
        event.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: source)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isHeld ? 1 : 0)
        try window.sendEvent(#require(NSEvent(cgEvent: event)))
    }

    private func rest(_ desktop: DesktopAsk) {
        desktop.talk.changedAt = .now - DesktopTalk.rest
    }

    private func letPressWork() async throws {
        try await Task.sleep(for: .milliseconds(60))
    }

    @Test("Two fast presses on a plan with two steps approve one step [control:desktop-return-twice]")
    func twoFastPresses() async throws {
        let (mac, window) = try await openCard("Click Next Page then click Next Page")
        let desktop = mac.ask.services.desktop
        defer {
            suite.windows.state.withLock { $0.afterPress = nil }
            mac.ask.services.closeDesktop()
        }
        try pressReturn(in: window)
        try await letPressWork()
        #expect(suite.windows.pressed.isEmpty, "the card had no rest")
        rest(desktop)
        try pressReturn(in: window)
        try pressReturn(in: window)
        try await suite.waitUntil { desktop.awaitsApproval && desktop.number == 2 }
        #expect(suite.windows.pressed == ["Next Page"])
        try pressReturn(in: window)
        try await letPressWork()
        #expect(suite.windows.pressed == ["Next Page"] && desktop.awaitsApproval)
        rest(desktop)
        try pressReturn(in: window)
        try await suite.waitUntil { suite.windows.pressed == ["Next Page", "Next Page"] }
    }

    @Test("A held Return never approves [control:desktop-return-held]")
    func heldKey() async throws {
        let (mac, window) = try await openCard("Click Next Page")
        let desktop = mac.ask.services.desktop
        defer { mac.ask.services.closeDesktop() }
        rest(desktop)
        for _ in 0 ..< 3 { try pressReturn(in: window, isHeld: true) }
        try await letPressWork()
        #expect(suite.windows.pressed.isEmpty && desktop.awaitsApproval)
    }

    enum Elsewhere: CaseIterable { case otherWindow, textField, program }

    @Test(
        "Return stays with another window, a text field and no program approves [control:desktop-return-place]",
        arguments: Elsewhere.allCases
    )
    func elsewhere(_ place: Elsewhere) async throws {
        let (mac, window) = try await openCard("Click Next Page")
        let desktop = mac.ask.services.desktop
        defer { mac.ask.services.closeDesktop() }
        rest(desktop)
        switch place {
        case .otherWindow:
            mac.ask.services.panel.yieldKeyFocus()
            try await suite.waitUntil { !mac.ask.services.panel.bar.isKey }
        case .textField:
            let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
            window.contentView?.addSubview(field)
            #expect(window.makeFirstResponder(field))
        case .program: break
        }
        try pressReturn(in: window, source: place == .program ? 4242 : 0)
        try await letPressWork()
        #expect(suite.windows.pressed.isEmpty && desktop.awaitsApproval)
        #expect((desktop.talk.notice == .notByHand) == (place == .program))
    }

    @Test("A press for an earlier card never approves the next one [control:desktop-return-card]")
    func earlierCard() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Click Preview", on: mac)
        let earlier = desktop.talk.changedAt
        await desktop.take(utterance: "No, Search", on: mac)
        desktop.talk.changedAt = .now - DesktopTalk.rest
        let shown = desktop.phase
        await desktop.approveByHand(DesktopHand(.hardware), shown: earlier, on: mac, desktop.approveShown)
        #expect(desktop.phase == shown && suite.windows.pressed.isEmpty)
        desktop.reset()
        await desktop.take(utterance: "Click Preview", on: mac)
        desktop.talk.changedAt = .now - DesktopTalk.rest
        let card = desktop.talk.changedAt
        await desktop.approveByHand(DesktopHand(.hardware), shown: card, on: mac, desktop.approveShown)
        #expect(suite.windows.pressed == ["Preview"])
    }

    @Test("The button shows the key that works now [control:desktop-return-rest]")
    func shownKey() {
        #expect(DesktopApprovalKey(isBarKey: true, everywhere: .enter)?.title == "↩")
        #expect(DesktopApprovalKey(isBarKey: false, everywhere: .enter)?.title == "⌃⇧↩")
        #expect(DesktopApprovalKey(isBarKey: false, everywhere: .off) == nil)
    }
}
