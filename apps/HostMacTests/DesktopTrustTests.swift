import AppKit
import AskEngine
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("A request with no known hand waits at each step, also after a correction [control:desktop-approval-hand]")
    func programStart() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        desktop.words = "Preview then Next Page"
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1)
        await desktop.take(utterance: "No, Next Page", on: mac)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        await desktop.take(utterance: "stop", on: mac)
        desktop.words = "Preview"
        await desktop.find(on: mac)
        await desktop.take(utterance: "No, Next Page", on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty, "\(desktop.phase)")
        await desktop.take(utterance: "stop", on: mac)
        await desktop.take(utterance: "Click Preview", on: mac)
        #expect(windows.pressed == ["Preview"], "\(desktop.phase)")
    }

    @Test(
        "Dictation counts as the person only when the bar was empty before [control:desktop-approval-draft]",
        arguments: [
            "", "Click"
        ]
    )
    func dictatedStart(before: String) async throws {
        let mac = try makeFreeMac()
        let options = mac.ask.services.preferences
        (options.previewSpeech, options.listening) = (true, .tap)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let backend = FakeDictationBackend()
        desktop.words = before
        desktop.dictate(on: mac, using: backend)
        try await waitUntil { desktop.draft.phase == .listening }
        try #require(backend.latestSession).emit(.finalized("Preview"))
        try await waitUntil { desktop.words.hasSuffix("Preview") }
        await desktop.draft.stop()
        try await waitUntil { desktop.awaitsApproval || !windows.pressed.isEmpty }
        #expect(windows.pressed == (before.isEmpty ? ["Preview"] : []), "\(desktop.phase)")
    }

    @Test("The Ask panel lowers the trust for a click of a program and never raises it", arguments: [0, 4242])
    func panelClick(sender: Int64) throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        let window = DesktopRequestPanel(
            contentRect: CGRect(x: 0, y: 0, width: 80, height: 40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.check = { desktop.check($0) }
        let click = try #require(CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseDown,
            mouseCursorPosition: .zero,
            mouseButton: .left
        ))
        click.setIntegerValueField(.eventSourceUnixProcessID, value: sender)
        click.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for trusted in [true, false] {
            desktop.talk.isTrusted = trusted
            try window.sendEvent(#require(NSEvent(cgEvent: click)))
            #expect(desktop.talk.isTrusted == (trusted && sender == 0))
        }
    }

    @Test("A choice that a program made waits for the person [control:desktop-approval-choice]", arguments: [
        DesktopHand.Source.program, .hardware
    ])
    func programChoice(source: DesktopHand.Source) async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Next Page").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        desktop.words = "Next Page"
        await desktop.find(on: mac, trusted: true)
        guard case let .choose(pages, _) = desktop.phase, let page = pages.first else {
            Issue.record("Expected a choice, found \(desktop.phase)")
            return
        }
        desktop.check(DesktopHand(source))
        desktop.choose(page, on: mac)
        await desktop.proceed(on: mac)
        #expect(windows.pressed == (source == .program ? [] : ["Next Page"]))
        #expect(desktop.awaitsApproval == (source == .program))
    }

    @Test("Only a hand turns the approvals down [control:desktop-approval-consent]")
    func consentByHand() throws {
        let mac = try makeMac()
        let options = mac.ask.services.preferences
        #expect(!options.change(to: .destructive, by: DesktopHand(.program), on: mac))
        #expect(options.approval == .every)
        #expect(options.change(to: .destructive, by: DesktopHand(.hardware), on: mac))
        #expect(options.approval == .destructive)
        #expect(options.change(to: .every, by: DesktopHand(.program), on: mac) && options.approval == .every)
    }

    @Test("A voice that picks a guess of a model gets a review, not a press [control:desktop-approval-guess]")
    func spokenGuess() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Next Page").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        await desktop.take(utterance: "Next Page", on: mac)
        guard case let .choose(pages, _) = desktop.phase else {
            Issue.record("Expected a choice, found \(desktop.phase)")
            return
        }
        desktop.phase = .choose(pages, .model)
        await desktop.take(utterance: "the second one", on: mac)
        await desktop.proceed(on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty, "\(desktop.phase)")
    }

    @Test("A connected tool still needs a review for each step [control:desktop-approval-tool]")
    func toolStillAsks() async throws {
        let mac = try makeFreeMac()
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let look = Task { await link.handle(.look("Preview"), from: Data([3]), on: mac) }
        try await waitUntil { if case .share = desktop.phase { true } else { false } }
        await link.share(on: mac)
        let id = try await #require(UUID(uuidString: String(look.value.dropFirst().prefix(36))))
        let click = Task { await link.handle(.click(id), from: Data([3]), on: mac) }
        try await waitUntil { if case .review = desktop.phase { true } else { false } }
        await desktop.proceed(on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty)
        desktop.cancel()
        _ = await click.value
        #expect(windows.pressed.isEmpty)
    }
}

extension HostAskTests {
    @Test("A request from a phone still needs an approval for each step [control:desktop-approval-phone]")
    func phoneStillAsks() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.harness.controller.ask.services.preferences.approval = .destructive
        try await mac.ask("please press Preview")
        let request = try await mac.nextStep()
        #expect(mac.windows.pressed.isEmpty)
        try await mac.answer(request.approval, .denied)
        #expect(try await mac.nextEnd() == .denied)
        #expect(mac.windows.pressed.isEmpty)
    }
}
