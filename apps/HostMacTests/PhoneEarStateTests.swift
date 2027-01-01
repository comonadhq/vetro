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
}
