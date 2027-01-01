import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test(
        "While the phone has an open microphone, the Mac shows red, also while a person types [control:phone-mic-red]"
    )
    func openPhoneMicrophoneIsRed() async throws {
        let mac = try makeFreeMac()
        let lent = try await lend(mac)
        #expect(lent.desktop.microphone == .open)
        lent.desktop.words = "a request by hand"
        try await waitUntil { !lent.desktop.talk.ear.isRecording }
        #expect(lent.desktop.talk.isOn && lent.desktop.microphone == .open)
        #expect(mac.ask.services.hasOpenMicrophone)
        lent.desktop.words = ""
        front.front = nil
        try await waitUntil { lent.desktop.stage == .held }
        #expect(lent.desktop.microphone == .open)
        lent.phone.send(.closed(.stopped))
        await lent.lending.value
        #expect(lent.desktop.microphone != .open)
        try await waitUntil { lent.desktop.microphone == .off }
        await lent.stop()
    }

    @Test("A change of the app in front drops the words of the phone, and a cut drops none [control:phone-app-switch]")
    func changeOfTheAppDropsTheWords() async throws {
        let mac = try makeFreeMac()
        let lent = try await lend(mac)
        #expect(lent.phone.newest?.dropsBefore == 1)
        try lent.phone.say("Open No")
        try await waitUntil { lent.desktop.talk.heard == "Open No" }
        front.front = try FrontApp(
            processID: 77,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.other"), name: "Other"),
            opensWebPages: false
        )
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        #expect(lent.phone.newest?.dropsBefore == 2)
        try await waitUntil { lent.desktop.talk.ear.phase == .listening }
        try lent.phone.say("nonsense two", sentence: 2)
        try await waitUntil { lent.phone.newest?.sentence == 3 }
        #expect(lent.phone.newest?.dropsBefore == 2)
        await lent.stop()
    }

    @Test("Words that came while a person typed stay out of the next app [control:phone-app-switch-typing]")
    func earlyWordsStayOutOfTheNextApp() async throws {
        let mac = try makeFreeMac()
        let lent = try await lend(mac)
        lent.desktop.words = "a request by hand"
        try await waitUntil { !lent.desktop.talk.ear.isRecording }
        let sentence = try #require(lent.phone.newest?.sentence)
        try lent.phone.say("Open Notes", sentence: sentence)
        try await Task.sleep(for: .milliseconds(100))
        front.front = try FrontApp(
            processID: 77,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.other"), name: "Other"),
            opensWebPages: false
        )
        lent.desktop.words = ""
        try await waitUntil { lent.desktop.talk.ear.phase == .listening }
        try await waitUntil { lent.phone.newest?.sentence == sentence + 1 }
        #expect(lent.phone.newest?.dropsBefore == sentence + 1)
        #expect(lent.desktop.talk.heard.isEmpty)
        await lent.stop()
    }

    enum Loss: CaseIterable {
        case network, removal, password
    }

    @Test(
        "A lost line keeps the words that the Mac got, but a removal and a block drop them [control:phone-lost]",
        arguments: Loss.allCases
    )
    func lostLineKeepsTheWords(loss: Loss) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        try lent.phone.say("Click Preview")
        try await waitUntil { lent.desktop.talk.heard == "Click Preview" }
        switch loss {
        case .network: break
        case .removal: lent.phone.remove()
        case .password: power.setSecureEventInputEnabled(true)
        }
        lent.phone.lose()
        await lent.lending.value
        try await waitUntil { !lent.desktop.talk.isOn }
        if loss == .network {
            try await waitUntil { lent.desktop.awaitsApproval }
        } else {
            try await Task.sleep(for: .milliseconds(150))
            #expect(lent.desktop.phase == .idle && lent.desktop.words.isEmpty, "\(lent.desktop.phase)")
        }
        #expect(windows.pressed.isEmpty && !lent.desktop.runsUnasked(on: mac))
        power.setSecureEventInputEnabled(false)
        await lent.stop()
    }
}
