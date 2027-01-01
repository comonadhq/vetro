import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Fit to iPhone shows a window that fills the phone", .timeLimit(.minutes(1)))
@MainActor
struct ClientFitTests {
    @Test("One tap leaves Split, makes one display and puts the front window on it [control:client-fit-one-tap]")
    func oneTapShowsTheFrontWindow() async throws {
        let phone = try await FitPhone.start(windows: [11, 12], settleTime: .milliseconds(400))
        phone.store.displayFitChanged(to: DisplayFit(region: CGSize(width: 402, height: 301), isPad: false))
        phone.store.startFit(isPad: false)
        #expect(phone.store.isVetroDisplayOn)
        try await phone.wait { phone.store.screenSetup.view == .full }
        #expect(!phone.store.screenSetup.isKeyboardShown)
        phone.showFull()
        try await phone.wait { await phone.requests().count == 1 }
        #expect(await phone.requests() == [phone.request(.large)])
        #expect(phone.savedSetup?.view != .full)

        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { phone.store.fitMessage != nil }
        #expect(await phone.steps() == ["list", "display", "list", "one 11 on 77"])
        #expect(phone.store.shownKinds == [.displayFitted])
        #expect(phone.saved == DeviceDisplayChoice(isOn: true, textSize: .large))
        #expect(phone.savedSetup?.view == .full)

        phone.store.endMessages(phone.store.openMessages.map(\.id))
        #expect(phone.store.fitMessage == nil && phone.store.isVetroDisplayOn)
        await phone.stop()
    }

    @Test("Undo gives back Split, the keyboard, the old display and the old choice [control:client-fit-undo]")
    func undoGivesBackTheOldPicture() async throws {
        let phone = try await FitPhone.start(windows: [11])
        await phone.store.selectDisplay(2)
        try await phone.answer(with: phone.second, revision: 2)
        try await phone.fit(revision: 3)

        phone.store.advanceFit(.undo)
        #expect(!phone.store.isVetroDisplayOn && phone.store.fitMessage == nil)
        #expect(phone.store.screenSetup == FitPhone.split && phone.savedSetup == FitPhone.split)
        #expect(phone.saved?.isOn == false)
        try await phone.wait { await phone.requests() == [phone.request(.large), nil] }
        try await phone.answer(with: phone.own, revision: 4)
        try await phone.wait { await phone.steps().suffix(2) == ["display off", "show 2"] }
        await phone.stop()
    }

    @Test("A window that cannot move ends the display, and the reason stays [control:client-fit-refused]", arguments: [
        WindowRefusal.cannotMove, .notAllowed, .notResponding, nil
    ])
    func refusedWindowEndsTheDisplay(refusal: WindowRefusal?) async throws {
        let phone = try await FitPhone.start(
            windows: [11],
            moves: refusal.map { .refused($0, windowID: 11) },
            arrangeLimit: refusal == nil ? .milliseconds(40) : .seconds(10)
        )
        try await phone.askForTheDisplay()
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { await phone.requests() == [phone.request(.large), nil] }
        try await phone.answer(with: phone.own, revision: 3)

        try await phone.wait { phone.store.displayFocusState.surfaceNoticeBanner != nil }
        let reason = refusal?.message(app: "Mail") ?? "The Mac gave no answer."
        #expect(phone.notice == String(localized: reason))
        #expect(phone.store.screenSetup == FitPhone.split)
        #expect(phone.saved == DeviceDisplayChoice(isOn: false, textSize: .large))
        #expect(await !phone.steps().contains("window alone"))
        #expect(phone.store.deviceDisplay.fitting == .idle)
        await phone.stop()
    }

    @Test("A window that is too large gets two larger displays, and none is saved [control:client-fit-too-large]")
    func largeWindowGetsLargerDisplays() async throws {
        let phone = try await FitPhone.start(windows: [11], moves: .refused(.tooLarge, windowID: 11))
        try await phone.askForTheDisplay()
        for (count, revision) in [(1, 2), (2, 3), (3, 4)] {
            try await phone.wait { await phone.requests().count == count }
            try await phone.answerWithTheVetroDisplay(revision: UInt64(revision))
            if count < 3 {
                #expect(phone.saved == DeviceDisplayChoice(isOn: true, textSize: .large))
            }
        }
        try await phone.wait { await phone.requests().count == 4 }
        #expect(await phone.requests() == [
            phone.request(.large), phone.request(.standard), phone.request(.moreSpace), nil
        ])
        try await phone.answer(with: phone.own, revision: 5)
        try await phone.wait { phone.store.displayFocusState.surfaceNoticeBanner != nil }
        #expect(phone.saved == DeviceDisplayChoice(isOn: false, textSize: .large))
        #expect(phone.store.deviceDisplay.textSize == .large)
        await phone.stop()
    }

    @Test("A Mac with a display and no window keeps its display and says so [control:client-fit-no-window]")
    func noWindowKeepsTheDisplay() async throws {
        let phone = try await FitPhone.start(windows: [])
        phone.store.startFit(isPad: false)
        try await phone.wait { phone.store.displayFocusState.surfaceNoticeBanner != nil }
        #expect(phone.notice == "The Mac shows no window now. Open one on the Mac.")
        #expect(phone.store.screenSetup == FitPhone.split)
        await phone.settle()
        #expect(await phone.requests().isEmpty)
        await phone.stop()
    }

    @Test(
        "A lock of the phone in each step leaves no display [control:client-fit-locked]",
        arguments: LockTime.allCases
    )
    func lockLeavesNoDisplay(time: LockTime) async throws {
        let phone = try await FitPhone.start(
            windows: [11],
            moves: nil,
            settleTime: time == .beforeTheRequest ? .milliseconds(400) : .milliseconds(50)
        )
        switch time {
        case .beforeTheRequest:
            phone.store.startFit(isPad: false)
            try await phone.wait { phone.store.screenSetup.view == .full }
        case .duringTheRequest:
            try await phone.askForTheDisplay()
        case .duringTheMove:
            try await phone.askForTheDisplay()
            try await phone.answerWithTheVetroDisplay(revision: 2)
            try await phone.wait { await phone.steps().last == "one 11 on 77" }
        }
        phone.store.hideWindowsForLock()
        await phone.settle()
        let requests = await phone.requests()
        #expect(requests == (time == .beforeTheRequest ? [] : [phone.request(.large), nil]))
        if time != .beforeTheRequest {
            try await phone.answer(with: phone.own, revision: 3)
        }
        #expect(phone.store.deviceDisplay.fitting == .idle)
        #expect(phone.store.screenSetup == FitPhone.split)
        #expect(phone.saved?.isOn != true && phone.store.displayFocusState.surfaceNoticeBanner == nil)
        await phone.settle()
        #expect(await phone.requests() == requests)
        await phone.stop()
    }

    @Test("A page that closes during the fit does not stop it [control:client-fit-closed-page]")
    func closedPageKeepsTheFit() async throws {
        let phone = try await FitPhone.start(windows: nil)
        phone.store.startFit(isPad: false)
        phone.store.closeWindows()
        await phone.transport.answerWindows([11])
        try await phone.wait { phone.store.screenSetup.view == .full }
        await phone.stop()
    }

    @Test("The switch turns the fit off in each step and asks for no display [control:client-fit-switch-off]")
    func switchTurnsTheFitOff() async throws {
        let phone = try await FitPhone.start(windows: nil)
        phone.store.setFit(isOn: true)
        #expect(phone.store.isVetroDisplayOn && phone.store.deviceDisplay.fitting.isWorking)
        phone.store.setFit(isOn: false)
        #expect(!phone.store.isVetroDisplayOn)
        await phone.transport.answerWindows([11])
        await phone.settle()
        #expect(await phone.steps() == ["list"])
        await phone.stop()
    }

    enum TapTime: CaseIterable {
        case findingTheWindow
        case makingTheDisplay
        case bringingTheWindow
    }

    private func phoneInAFit(at time: TapTime) async throws -> FitPhone {
        let phone = try await FitPhone.start(windows: [11, 12], moves: nil)
        phone.store.loadWindows()
        try await phone.wait { phone.store.windows.board != nil }
        if time == .findingTheWindow {
            await phone.transport.answerWindows(moves: nil) { _ in nil }
            phone.store.startFit(isPad: false)
            return phone
        }
        try await phone.askForTheDisplay()
        if time == .bringingTheWindow {
            try await phone.answerWithTheVetroDisplay(revision: 2)
            try await phone.wait { await phone.steps().last == "one 11 on 77" }
        }
        return phone
    }

    @Test(
        "A tap on a display in each step ends the fit [control:client-fit-other-display]",
        arguments: TapTime.allCases
    )
    func displayTapEndsTheFit(time: TapTime) async throws {
        let phone = try await phoneInAFit(at: time)
        #expect(phone.store.deviceDisplay.fitting.isWorking && phone.store.isDisplayTapPossible)
        let requests = await phone.requests()

        await phone.store.selectDisplay(2)
        #expect(phone.store.deviceDisplay.fitting == .idle && phone.store.windows.arranging == nil)
        #expect(!phone.store.isDisplayTapPossible)
        try await phone.answer(with: phone.second, revision: 3)
        #expect(phone.store.activeDisplayID == 2 && phone.store.isDisplayTapPossible)
        #expect(phone.store.screenSetup == FitPhone.split)
        await phone.settle()
        #expect(await phone.steps().last == "show 2")
        #expect(await phone.requests() == requests)
        await phone.stop()
    }

    @Test(
        "A tap on a window in each step ends the fit and shows that window [control:client-fit-other-window]",
        arguments: TapTime.allCases
    )
    func windowTapEndsTheFit(time: TapTime) async throws {
        let phone = try await phoneInAFit(at: time)
        #expect(phone.store.deviceDisplay.fitting.isWorking && phone.store.isWindowTapPossible)
        let requests = await phone.requests()

        try phone.store.tapWindow(#require(phone.store.shownWindows.first { $0.id == 12 }))
        #expect(phone.store.deviceDisplay.fitting == .idle)
        #expect(phone.store.screenSetup == FitPhone.split && phone.savedSetup == FitPhone.split)
        let arranging = try #require(phone.store.windows.arranging)
        #expect(arranging.work == .row(12) && arranging.displayID == (time == .bringingTheWindow ? 77 : 1))
        if time == .findingTheWindow {
            await phone.transport.answerWindows([11, 12], moves: nil)
        }
        if time == .makingTheDisplay {
            try await phone.wait { await phone.steps().last == "show 1" }
            #expect(await !phone.arrangements().contains(arranging.id))
            try await phone.answer(with: phone.own, revision: 3)
        }
        try await phone.wait { await phone.arrangements().last == arranging.id }
        try await phone.transport.enqueueInbound(WireFrame.control(.windows(.arranged(requestID: arranging.id, .done))))
        try await phone.wait { phone.store.windows.doneCount == 1 }
        #expect(phone.store.activeDisplayID == arranging.displayID)
        await phone.settle()
        #expect(await phone.requests() == requests)
        await phone.stop()
    }

    enum LockTime: CaseIterable {
        case beforeTheRequest
        case duringTheRequest
        case duringTheMove
    }
}

@Suite("The next Session never opens on an empty display", .timeLimit(.minutes(1)))
@MainActor
struct ClientFitNextSessionTests {
    private static let on = DeviceDisplayChoice(isOn: true, textSize: .large)

    @Test("A saved display comes with the front window and says nothing [control:client-fit-next-session]")
    func savedDisplayComesWithAWindow() async throws {
        let phone = try await FitPhone.start(saved: Self.on, windows: [12, 11])
        phone.showFull()
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { await phone.steps() == ["list", "display", "list", "one 12 on 77"] }
        try await phone.wait { phone.store.deviceDisplay.fitting == .idle }
        #expect(phone.store.shownKinds.isEmpty && phone.store.windows.doneCount == 0)
        #expect(phone.store.screenSetup == FitPhone.split)
        #expect(phone.saved == Self.on)
        await phone.stop()
    }

    @Test(
        "With no window, no display comes, and the choice stays [control:client-fit-next-session-empty]",
        arguments: NoWindow.allCases
    )
    func noWindowKeepsTheOwnDisplay(reason: NoWindow) async throws {
        let phone = try await FitPhone.start(
            saved: Self.on,
            windows: reason == .emptyList ? [] : nil,
            answerLimit: reason == .noAnswer ? .milliseconds(30) : .seconds(5),
            features: reason == .olderMac ? .v1Baseline.subtracting(.windowArrangement) : .v1Baseline
        )
        if reason == .blockedList {
            await phone.transport.answerWindows { _ in .blocked(.screenLocked) }
        }
        phone.showFull()
        await phone.settle()
        try await phone.wait { !phone.store.deviceDisplay.fitting.isWorking }
        #expect(await phone.requests().isEmpty)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil && phone.store.shownKinds.isEmpty)
        #expect(phone.saved == Self.on && phone.store.deviceDisplay.isFirstRequestDue)
        await phone.stop()
    }

    @Test("A refused window ends the display and keeps the choice [control:client-fit-next-session-refused]")
    func refusedWindowKeepsTheChoice() async throws {
        let phone = try await FitPhone.start(
            saved: Self.on,
            windows: [11],
            moves: .refused(.cannotMove, windowID: 11)
        )
        phone.showFull()
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.answerWithTheVetroDisplay(revision: 2)
        try await phone.wait { await phone.requests() == [phone.request(.large), nil] }
        try await phone.answer(with: phone.own, revision: 3)
        try await phone.wait { phone.store.displayFocusState.surfaceNoticeBanner != nil }
        #expect(phone.notice == String(localized: WindowRefusal.cannotMove.message(app: "Mail")))
        #expect(phone.saved == Self.on)
        await phone.settle()
        #expect(await phone.requests().count == 2)
        await phone.stop()
    }

    @Test("A locked Mac gets nothing, and after the unlock the list goes out first [control:client-fit-after-unlock]")
    func lockedMacWaitsForTheUnlock() async throws {
        let phone = try await FitPhone.start(saved: Self.on, windows: [11])
        phone.store.handleIncomingInputBlock(.screenLocked)
        phone.showFull()
        await phone.settle()
        #expect(await phone.steps().isEmpty)

        phone.store.handleIncomingInputBlock(nil)
        phone.store.settleDeviceDisplay()
        try await phone.wait { await phone.steps() == ["list", "display"] }
        await phone.stop()
    }

    @Test("The return after a lost link brings a window again [control:client-fit-return]")
    func returnBringsAWindow() async throws {
        let phone = try await SessionPhone.start(wantsVetroDisplay: true, reconnects: true)
        phone.store.displayFitChanged(to: DisplayFit(region: CGSize(width: 402, height: 750), isPad: false))
        phone.store.openMac(phone.studio)
        for count in 1 ... 2 {
            try await phone.wait("the connection \(count)") {
                phone.shelf.count >= count && phone.store.connectionState.isConnected
            }
            let transport = try #require(phone.shelf.last)
            await transport.answerWindows([11])
            try await phone.wait("the display \(count)") { await phone.displayRequests().count == 1 }
            let request = try #require(phone.store.displayFocusState.pendingRequestID)
            try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
                info: makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 514, height: 960),
                surfaceRevision: 2,
                requestID: request
            ))
            try await phone.wait("the window \(count)") { await transport.windowSteps.last == "one 11 on 77" }
            if count == 1 {
                await transport.simulateDrop()
            }
        }
        await phone.stop()
    }

    enum NoWindow: CaseIterable {
        case emptyList
        case blockedList
        case noAnswer
        case olderMac
    }
}

@MainActor
struct FitPhone {
    static let split = ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)

    let store: WorkspaceStore
    let transport: ScriptedDisplayFocusTransport
    let hostKey: String
    let defaults: UserDefaults
    let own: DisplaySurfaceInfo
    let second: DisplaySurfaceInfo
    let fitted: DisplaySurfaceInfo
    let settleTime: Duration

    static func start(
        saved: DeviceDisplayChoice? = nil,
        windows: [UInt32]?,
        moves: WindowArrangeOutcome? = .done,
        answerLimit: Duration = .seconds(5),
        arrangeLimit: Duration = .seconds(10),
        settleTime: Duration = .milliseconds(50),
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> Self {
        let defaults = try #require(UserDefaults(suiteName: "fit-\(UUID().uuidString)"))
        let fixture = try await makeDisplayFocusClientFixture(
            features: features,
            productivityConfig: ClientProductivityConfiguration(
                toolbarDefaults: defaults,
                windowAnswerLimit: answerLimit,
                windowArrangeLimit: arrangeLimit,
                displaySettleTime: settleTime
            )
        )
        let phone = try Self(
            store: fixture.store,
            transport: fixture.transport,
            hostKey: fixture.hostRecord.publicKeyHex,
            defaults: defaults,
            own: makeDisplayInfo(id: 1, width: 320, height: 180),
            second: makeDisplayInfo(id: 2, width: 640, height: 360),
            fitted: makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 514, height: 960),
            settleTime: settleTime
        )
        if let windows {
            await phone.transport.answerWindows(windows, moves: moves)
        }
        phone.store.applyScreenSetup(split)
        phone.store.saveScreenSetup()
        if let saved {
            DeviceDisplayPreference.save(saved, hostKey: phone.hostKey, to: defaults)
        }
        phone.store.loadDeviceDisplayChoice(isPad: false)
        if saved == nil {
            phone.showFull()
        }
        return phone
    }

    var saved: DeviceDisplayChoice? {
        DeviceDisplayPreference.load(hostKey: hostKey, from: defaults)
    }

    var savedSetup: ScreenSetup? {
        ScreenSetupPreference.load(hostKey: hostKey, from: defaults)
    }

    var notice: String? {
        store.displayFocusState.surfaceNoticeBanner.map { String(localized: $0) }
    }

    func showFull() {
        store.displayFitChanged(to: DisplayFit(region: CGSize(width: 402, height: 750), isPad: false))
    }

    func request(_ size: MacTextSize) -> VirtualDisplayRequest? {
        DisplayFit(region: CGSize(width: 402, height: 750), isPad: false).request(for: size)
    }

    func requests() async -> [VirtualDisplayRequest?] {
        await transport.displayRequests
    }

    func steps() async -> [String] {
        await transport.windowSteps
    }

    func arrangements() async -> [UUID] {
        await transport.sentControlMessages.compactMap {
            if case let .windows(.arrange(id, _, _)) = $0 { id } else { nil }
        }
    }

    func askForTheDisplay() async throws {
        store.startFit(isPad: false)
        try await wait { await requests().count == 1 }
    }

    func fit(revision: UInt64) async throws {
        try await askForTheDisplay()
        try await answerWithTheVetroDisplay(revision: revision)
        try await wait { store.fitMessage != nil }
    }

    func answerWithTheVetroDisplay(revision: UInt64) async throws {
        try await answer(with: fitted, revision: revision)
    }

    func answer(with info: DisplaySurfaceInfo, revision: UInt64) async throws {
        try await wait { store.displayFocusState.pendingRequestID != nil }
        let request = try #require(store.displayFocusState.pendingRequestID)
        try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info, surfaceRevision: revision, requestID: request
        ))
        try await wait { store.displayFocusState.pendingRequestID != request }
    }

    func settle() async {
        try? await Task.sleep(for: settleTime * 2 + .milliseconds(100))
    }

    func wait(_ condition: () async -> Bool) async throws {
        try await waitForClientCondition(condition: condition)
    }

    func stop() async {
        await store.disconnect(reason: "test complete")
    }
}
