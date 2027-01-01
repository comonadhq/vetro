import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private func tell(_ words: String, to desktop: DesktopAsk, on mac: HostSessionController) async {
        await desktop.take(utterance: words, on: mac)
    }

    enum Quiet: CaseIterable { case lock, password, turnedOff, close, hidden }

    @Test(
        "A lock, a password field or a closed bar forgets the conversation [control:desktop-talk-forget]",
        arguments: Quiet.allCases
    )
    func forgets(_ quiet: Quiet) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let backend = FakeDictationBackend()
        if quiet == .hidden { mac.ask.services.panel.show(mac) }
        await tell("Click Preview", to: desktop, on: mac)
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        switch quiet {
        case .lock: power.setScreenLocked(true)
        case .password: power.setSecureEventInputEnabled(true)
        case .turnedOff: mac.turnAsk(false)
        case .close: mac.ask.services.closeDesktop()
        case .hidden: mac.ask.services.panel.close()
        }
        try await waitUntil { !desktop.talk.isOn && desktop.talk.conversation.turns.isEmpty }
        #expect(!desktop.talk.ear.isRecording)
        #expect(desktop.talk.conversation.subject == Conversation.Subject())
        #expect(windows.pressed.isEmpty)
    }

    @Test("A quiet conversation forgets itself with the bar open [control:desktop-talk-quiet]")
    func quietConversation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        #expect(desktop.talk.quietLimit == .seconds(300))
        desktop.talk.quietLimit = .milliseconds(150)
        await tell("Click Preview", to: desktop, on: mac)
        #expect(desktop.talk.conversation.turns.count == 1)
        try await waitUntil { desktop.talk.conversation.turns.isEmpty }
        #expect(desktop.talk.conversation.subject == Conversation.Subject())
    }

    @Test("A folded bar ends the microphone [control:desktop-talk-fold]")
    func foldedBar() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let panel = mac.ask.services.panel
        defer { mac.ask.services.closeDesktop() }
        panel.show(mac)
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        panel.fold()
        #expect(panel.bar.folded && !desktop.talk.isOn && !desktop.talk.ear.isRecording)
    }

    @Test("The bar shows on each Space while the microphone is on [control:desktop-talk-space]")
    func barOnEachSpace() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let panel = mac.ask.services.panel
        defer { mac.ask.services.closeDesktop() }
        panel.show(mac)
        let window = try #require(panel.window)
        #expect(!window.collectionBehavior.contains(.canJoinAllSpaces))
        desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        try await waitUntil { window.collectionBehavior.contains(.canJoinAllSpaces) }
        desktop.endTalk()
        try await waitUntil { !window.collectionBehavior.contains(.canJoinAllSpaces) }
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
    }

    @Test("A shortcut of macOS fills in the request and starts nothing [control:desktop-intent-draft]")
    func intentDraft() async throws {
        let mac = try makeMac()
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Preview", on: mac) }
        mac.turnAsk(true)
        defer { mac.ask.services.closeDesktop() }
        try AskIntentDoor.draft("Preview", on: mac)
        let desktop = mac.ask.services.desktop
        #expect(desktop.words == "Preview" && desktop.phase == .idle && !desktop.talk.isOn)
        #expect(windows.pressed.isEmpty)
        await desktop.find(on: mac)
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Send", on: mac) }
        #expect(desktop.words == "Preview")
        power.setScreenLocked(true)
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Send", on: mac) }
    }
}
