import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("A Mac with no display gets one from the phone", .timeLimit(.minutes(1)))
@MainActor
struct ClientFitNoDisplayTests {
    private static let on = DeviceDisplayChoice(isOn: true, textSize: .large)

    @Test("The button in the message gives a picture with no open window [control:client-fit-no-display]")
    func buttonGivesAPicture() async throws {
        let phone = try await FitPhone.start(windows: [])
        #expect(!phone.store.offersTheOnlyDisplay)
        try await phone.loseEachDisplay()
        #expect(
            phone.notice
                == "The Mac has no display now. Let Vetro make one for this device, or connect a display."
        )
        #expect(phone.store.offersTheOnlyDisplay)

        phone.store.makeTheOnlyDisplay()
        #expect(phone.notice == nil && !phone.store.offersTheOnlyDisplay)
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { phone.store.fitMessage != nil }
        #expect(phone.store.isVirtualDisplayActive && phone.notice == nil)
        #expect(phone.saved == Self.on)
        await phone.settle()
        #expect(await phone.steps() == ["list", "display", "list"])
        await phone.stop()
    }

    @Test("The next Session brings the display with no tap and no window [control:client-fit-no-display-saved]")
    func savedDisplayComesWithNoWindow() async throws {
        let phone = try await FitPhone.start(saved: Self.on, windows: [])
        try await phone.loseEachDisplay()
        phone.showFull()
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { await phone.steps() == ["list", "display", "list"] }
        try await phone.wait { phone.store.deviceDisplay.fitting == .idle }
        await phone.settle()
        #expect(await phone.requests() == [phone.request(.large)])
        #expect(phone.store.isVirtualDisplayActive && phone.notice == nil)
        #expect(phone.saved == Self.on)
        await phone.stop()
    }

    @Test("A Mac app that cannot do it gets no button and the old advice [control:client-fit-no-display-older]")
    func olderMacAppGetsNoButton() async throws {
        let phone = try await FitPhone.start(
            windows: nil,
            features: .v1Baseline.subtracting(.windowArrangement)
        )
        try await phone.loseEachDisplay()
        #expect(phone.notice == "The Mac has no display now. Open its lid or connect a display.")
        #expect(!phone.store.offersTheOnlyDisplay)
        await phone.stop()
    }
}

private extension FitPhone {
    func loseEachDisplay() async throws {
        try await transport.enqueueInbound([
            .control(.displaysUpdated([])),
            .control(.surfaceChanged(.unavailable(.noDisplays)))
        ])
        try await wait { store.unavailableSurfaceReason == .noDisplays }
    }
}
