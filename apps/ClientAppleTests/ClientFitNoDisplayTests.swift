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

    @Test("The button ends the search for a window from the first screen [control:client-fit-window-lookup]")
    func buttonEndsTheSearchForAWindow() async throws {
        let phone = try await FitPhone.start(windows: [])
        try await phone.loseEachDisplay()
        let lookup = try await phone.lookForAWindow()

        phone.store.makeTheOnlyDisplay()
        try #require(phone.store.windows.listID != nil)
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.transport.enqueueInbound(
            .control(.windowList(requestID: lookup, catalogRevision: 9, windows: []))
        )
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { phone.store.fitMessage != nil }
        #expect(phone.store.firstScreen.wanted == nil && phone.notice == nil)
        #expect(await phone.steps() == ["list", "display", "list"])
        await phone.stop()
    }

    @Test("A monitor that goes away during the fit leaves the new display [control:client-fit-monitor-gone]")
    func lostMonitorKeepsTheNewDisplay() async throws {
        let phone = try await FitPhone.start(windows: [11], moves: nil)
        try await phone.askForTheDisplay()
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { await phone.steps().last == "one 11 on 77" }
        let move = try #require(await phone.arrangements().last)
        let fitted = DisplayDescriptor(id: 77, name: "Vetro Display", width: 514, height: 960, scaleFactor: 2)

        try await phone.transport.enqueueInbound([
            .control(.displaysUpdated([fitted])),
            .control(.windows(.arranged(requestID: move, .refused(.windowGone, windowID: 11))))
        ])
        try await phone.wait { phone.store.windows.arranging == nil }
        #expect(!phone.store.deviceDisplay.fitting.isWorking)
        #expect(phone.notice == String(localized: ClientWindowsState.Problem.windowGone.message))
        await phone.settle()
        #expect(await phone.requests() == [phone.request(.large)])
        #expect(phone.store.isVirtualDisplayActive && phone.saved == Self.on)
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

    func lookForAWindow() async throws -> UUID {
        let window = try #require(SampleWindows.board([11], revision: 1).windows.first).window
        let token = store.activeSessionToken
        store.firstScreen.wanted = WantedPlace(connectToken: token, target: .window(RecentWindow(window)))
        await store.openWantedPlace(token: token)
        return try #require(store.displayFocusState.pendingWindowListRequestID)
    }
}
