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
}
