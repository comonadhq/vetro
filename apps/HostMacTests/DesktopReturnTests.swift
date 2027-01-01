import AppKit
import SwiftUI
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

    private func rest(_ desktop: DesktopAsk) async throws {
        try await suite.waitUntil { desktop.talk.isRested() }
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
        try await Task.sleep(for: .milliseconds(80))
        #expect(suite.windows.pressed.isEmpty, "the card had no rest")
        try await rest(desktop)
        try pressReturn(in: window)
        try pressReturn(in: window)
        try await suite.waitUntil { desktop.awaitsApproval && desktop.number == 2 }
        #expect(suite.windows.pressed == ["Next Page"])
        try pressReturn(in: window)
        try await Task.sleep(for: .milliseconds(80))
        #expect(suite.windows.pressed == ["Next Page"] && desktop.awaitsApproval)
        try await rest(desktop)
        try pressReturn(in: window)
        try await suite.waitUntil { suite.windows.pressed == ["Next Page", "Next Page"] }
    }

    @Test("A held Return never approves [control:desktop-return-held]")
    func heldKey() async throws {
        let (mac, window) = try await openCard("Click Next Page")
        let desktop = mac.ask.services.desktop
        defer { mac.ask.services.closeDesktop() }
        try await rest(desktop)
        for _ in 0 ..< 12 {
            try pressReturn(in: window, isHeld: true)
            try await Task.sleep(for: .milliseconds(30))
        }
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
        try await rest(desktop)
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
        try await Task.sleep(for: .milliseconds(120))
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

    @Test("The button shows its rest, and the key that works now [control:desktop-return-rest]")
    func shownRest() throws {
        #expect(DesktopTalk.rest == .milliseconds(700))
        #expect(DesktopApprovalKey(isBarKey: true, everywhere: .enter)?.title == "↩")
        #expect(DesktopApprovalKey(isBarKey: false, everywhere: .enter)?.title == "⌃⇧↩")
        #expect(DesktopApprovalKey(isBarKey: false, everywhere: .off) == nil)
        let copper = try [CGFloat(0), 0.5, 1].map(copperPixels)
        #expect(copper[0] < copper[2] / 20)
        #expect(copper[1] > copper[2] / 3 && copper[1] < copper[2] * 2 / 3, "\(copper)")
        let text = try visibleText(
            of: Button("Do It") {}.buttonStyle(DesktopApproveStyle(fill: 0)).padding(20), expecting: ["Do It"]
        )
        #expect(text.showsAll, "\(text)")
    }

    private func copperPixels(_ fill: CGFloat) throws -> Int {
        let button = Button("Do It") {}.buttonStyle(DesktopApproveStyle(fill: fill))
        let image = try #require(NSBitmapImageRep(data: hostPNG(of: button, in: .aqua)))
        var count = 0
        for x in 0 ..< image.pixelsWide {
            for y in 0 ..< image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else {
                    continue
                }
                if color.redComponent > 0.68, color.redComponent - color.blueComponent > 0.42 { count += 1 }
            }
        }
        return count
    }
}
