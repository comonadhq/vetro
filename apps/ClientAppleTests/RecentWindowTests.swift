import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("One tap opens a Mac window", .serialized)
struct RecentWindowTests {
    @Test("The tap opens the same window with the new number of the list [control:open-window-exact]")
    func tapOpensTheSameWindow() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.answerList([phone.window(77, "Mail", app: "Mail", revision: 9), notes], revision: 9)
        try await phone.wait("the window") { await phone.focused() == [notes.identity] }
        #expect(await phone.displayRequests().isEmpty)

        try await phone.answerFocus(rejection: nil)
        try await phone.wait("the end of the wish") { phone.store.firstScreen.wanted == nil }
        await phone.stop()
    }

    @Test(
        "A window that is gone gives the desktop, its Vetro Display and the reason [control:open-window-closed]",
        arguments: [false, true]
    )
    func goneWindowGivesTheDesktop(isRefusedByTheMac: Bool) async throws {
        let phone = try await SessionPhone.start(wantsVetroDisplay: true)
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        phone.store.displayFitChanged(to: DisplayFit(
            region: CGSize(width: 402, height: 500),
            isPad: false
        ))
        try await Task.sleep(for: .milliseconds(60))
        #expect(await phone.displayRequests().isEmpty)

        try await phone.answerList(isRefusedByTheMac ? [notes] : [], revision: 9)
        if isRefusedByTheMac {
            try await phone.wait("the window") { await phone.focused().count == 1 }
            try await phone.answerFocus(rejection: .windowUnavailable)
        }
        try await phone.wait("the Vetro Display") { await phone.displayRequests().count == 1 }
        let reason: LocalizedStringResource = isRefusedByTheMac
            ? "Selected window is no longer available."
            : "The Mac does not show this window now. You see the desktop."
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == reason)
        #expect(await phone.focused().count == (isRefusedByTheMac ? 1 : 0))
        await phone.stop()
    }

    @Test("On a locked Mac, the window opens one time after the unlock [control:open-window-locked]")
    func lockedMacOpensTheWindowAfterTheUnlock() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.answerList([notes], revision: 9)
        try await phone.wait("the list") { !phone.store.displayFocusState.availableWindows.isEmpty }
        #expect(await phone.focused().isEmpty)

        try await phone.receive(phone.lockState(isLocked: false))
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the next list") { await phone.lists().count == 2 }
        try await phone.answerList([notes], revision: 10)
        try await phone.wait("the window") { await phone.focused().count == 1 }

        try await phone.answerFocus(rejection: nil)
        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(phone.lockState(isLocked: false))
        try await phone
            .wait("the end of the messages") { phone.store.macUnlockState.hostLockState?.isScreenLocked == false }
        #expect(await phone.focused().count == 1)
        await phone.stop()
    }

    @Test("A state of the Mac before the first list does not lose the window [control:open-window-two-lists]")
    func earlyStateDoesNotLoseTheWindow() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(phone.lockState(isLocked: false))
        try await phone.wait("the second request") { await phone.lists().count == 2 }
        let ids = await phone.lists()
        try await phone.receive(.windowList(requestID: ids[0], catalogRevision: 9, windows: [notes]))
        try await phone.receive(.windowList(requestID: ids[1], catalogRevision: 10, windows: [notes]))
        try await phone.wait("the window") { await phone.focused().count == 1 }
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
        await phone.stop()
    }

    @Test("Another request of the person ends the wait for a window [control:open-window-other-request]")
    func otherRequestEndsTheWait() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.answerList([notes], revision: 9)
        try await phone.wait("the list") { !phone.store.displayFocusState.availableWindows.isEmpty }

        await phone.store.selectDisplay(1)
        #expect(phone.store.firstScreen.wanted == nil)
        try await phone.receive(phone.lockState(isLocked: false))
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the unlock") { phone.store.inputBlockReason == nil }
        #expect(await phone.lists().count == 1)
        #expect(await phone.focused().isEmpty)
        await phone.stop()
    }

    @Test(
        "A Mac that shares nothing gives its own reason and gets no second request [control:open-window-blocked]",
        arguments: [InputBlockReason.sharingStopped, .screenRecordingMissing]
    )
    func blockedMacGivesItsOwnReason(reason: InputBlockReason) async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(.inputBlock(reason))
        try await phone.wait("the reason") { phone.store.firstScreen.wanted == nil }
        try await phone.answerList([], revision: 9)
        try await phone.wait("the empty list") { phone.store.displayFocusState.pendingWindowListRequestID == nil }
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
        #expect(await phone.lists().count == 1)
        await phone.stop()
    }

    @Test("A cancelled tap has no effect on the next Session [control:open-window-token]")
    func cancelledTapHasNoEffect() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.firstScreen.wanted = WantedPlace(connectToken: UUID(), target: .window(RecentWindow(notes)))
        try await phone.store.connect(to: phone.studio)
        try await phone.waitForList()
        #expect(phone.store.firstScreen.wanted == nil)
        try await phone.answerList([notes], revision: 9)
        try await phone.wait("the list") { !phone.store.displayFocusState.availableWindows.isEmpty }
        #expect(await phone.focused().isEmpty)
        await phone.stop()

        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.wait("the attempt") { phone.store.pendingConnectAttempt != nil }
        let token = try #require(phone.store.pendingConnectAttempt?.token)
        await phone.store.cancelPendingConnect(token: token, reason: "test")
        #expect(phone.store.firstScreen.wanted == nil)
    }

    @Test("A tap on another Mac replaces the first connection [control:connect-tap-replaces]")
    func secondTapReplacesTheFirst() async throws {
        let phone = try await SessionPhone.start()
        phone.store.openMac(phone.studio)
        phone.store.openMac(phone.laptop)
        try await phone.wait("the second Mac") { phone.store.connectionState.isConnected }
        #expect(phone.store.activeConnectedHostPublicKeyHex == phone.laptop.publicKeyHex)
        #expect(phone.store.pendingConnectAttempt == nil)
        await phone.stop()
    }

    @Test("Seven windows of three apps give four rows, and each app has one [control:recent-windows-four]")
    func fourRowsHoldEachApp() throws {
        let titles = [
            ("A", "Mail"),
            ("B", "Mail"),
            ("C", "Mail"),
            ("D", "Editor"),
            ("E", "Editor"),
            ("F", "Web"),
            ("G", "Web")
        ]
        let windows = try titles.enumerated().map { index, item in
            try RecentWindow(WindowDescriptor(
                identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 9, catalogRevision: 1),
                title: item.0,
                applicationName: item.1,
                bundleID: "com.example.\(item.1.lowercased())",
                availability: .visible
            ))
        }
        let recent = RecentWindows(all: windows, frontApp: "com.example.editor", atUnixSeconds: 0)
        #expect(recent.shown.map(\.title) == ["D", "A", "B", "F"])
        #expect(RecentWindows(all: Array(windows.prefix(2)), frontApp: nil, atUnixSeconds: 0).shown.count == 2)
    }

    @Test("The windows of a Mac leave five minutes after its Session [control:recent-windows-expire]")
    func windowsLeaveAfterFiveMinutes() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        phone.clock.advance(by: 4000)
        await phone.store.disconnect(reason: "user disconnected")
        await phone.store.checkMacs()
        #expect(phone.store.recentWindows(of: phone.studio)?.shown.map(\.title) == ["Notes"])

        phone.clock.advance(by: 299)
        await phone.store.checkMacs()
        #expect(phone.store.recentWindows(of: phone.studio) != nil)
        phone.clock.advance(by: 1)
        await phone.store.checkMacs()
        #expect(phone.store.firstScreen.windows.isEmpty)
    }

    @Test("The windows of a Mac also leave during a Session with another Mac [control:recent-windows-other-mac]")
    func windowsLeaveDuringAnotherSession() async throws {
        let phone = try await SessionPhone.start()
        phone.store.firstScreen.windowsLife = .milliseconds(200)
        try await phone.openSessionWithWindows()
        await phone.store.disconnect(reason: "user disconnected")
        phone.clock.advance(by: 300)
        phone.store.openMac(phone.laptop)
        try await phone.wait("the other Mac") { phone.store.connectionState.isConnected }
        try await phone.wait("no title of the first Mac") {
            phone.store.firstScreen.windows[phone.studio.publicKeyHex] == nil
        }
        await phone.stop()
    }

    @Test("A removed Mac leaves no window title, also not for the widget [control:recent-windows-forget]")
    func removedMacLeavesNoTitle() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        await phone.store.disconnect(reason: "user disconnected")
        let saved = try JSONEncoder().encode(phone.store.widgetSnapshotStore.loadRecovering())
        #expect(saved.range(of: Data("Notes".utf8)) == nil)
        await phone.store.removeHost(phone.studio)
        #expect(phone.store.firstScreen.windows.isEmpty)
    }

    @Test("The phone asks for no list while the person or the Mac is busy [control:recent-windows-requests]")
    func noListWhileBusy() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        let before = await phone.lists().count

        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        await phone.store.askForRecentWindows()
        phone.store.displayFocusState.isDisplayFocusSheetPresented = false
        for reason in [InputBlockReason.screenRecordingMissing, .sharingStopped, .screenLocked] {
            phone.store.handleIncomingInputBlock(reason)
            await phone.store.askForRecentWindows()
        }
        phone.store.handleIncomingInputBlock(.passwordField)
        phone.store.displayFocusState.pendingRequestID = UUID()
        await phone.store.askForRecentWindows()
        phone.store.displayFocusState.pendingRequestID = nil
        #expect(await phone.lists().count == before)

        try await phone.receive(.frontmostApp(FrontmostAppBundleID("com.example.mail")))
        try await phone.wait("one list for the new app") { await phone.lists().count == before + 1 }
        await phone.stop()
    }

    @Test("The search finds each window, and a function names its Mac [control:first-screen-search-windows]")
    func searchFindsWindowsAndFunctions() throws {
        let macs = [SessionPhone.mac("Studio Mac", key: "a"), SessionPhone.mac("MacBook Pro", key: "b")]
        let hits = try ["Report", "Mail", "Budget", "Notes", "Trip"].enumerated().map { index, title in
            try WindowHit(
                window: RecentWindow(WindowDescriptor(
                    identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 9, catalogRevision: 1),
                    title: title,
                    applicationName: "Editor",
                    bundleID: nil,
                    availability: .visible
                )),
                mac: macs[0]
            )
        }
        let trip = FirstScreenSearch(query: "trip edit", macs: macs, windows: hits, facts: FunctionFacts())
        #expect(trip.windows.map(\.window.title) == ["Trip"])
        #expect(FirstScreenSearch(query: " ", macs: macs, windows: hits, facts: FunctionFacts()).isEmpty)

        let lock = FunctionResults(query: "lock mac", macs: macs, facts: FunctionFacts())
        #expect(lock.now.map(\.id) == ["lockMac"])
        #expect(lock.inSession.map(\.id) == ["unlockMac"])
        #expect(lock.all.allSatisfy { $0.hits.map(\.mac) == macs && $0.block == nil })
        let ended = FunctionResults(query: "lock mac", macs: macs, facts: FunctionFacts(hasPlan: false))
        #expect(ended.all.allSatisfy { $0.block == .needsPlan })
    }

    @Test("App Lock ends the wait for a place [control:open-window-app-lock]")
    func appLockEndsTheWait() async throws {
        let phone = try await SessionPhone.start(isLocked: true)
        let store = phone.store
        #expect(store.faceIDLockController.isLocked)
        for target in [MacTarget.menus(word: "save"), .function(.zoom)] {
            let token = UUID()
            store.firstScreen.wanted = WantedPlace(connectToken: token, target: target)
            await store.openWantedPlace(token: token)
            #expect(store.firstScreen.wanted == nil)
            #expect(store.firstScreen.arrived == nil)
            #expect(!store.menus.isSheetPresented)
        }
        #expect(await store.unlockWithFaceID())
        store.firstScreen.wanted = WantedPlace(connectToken: UUID(), target: .menus(word: "save"))
        _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [])
        #expect(store.firstScreen.wanted == nil)
    }

    @Test("A function of the Session and a menu word open after the connection [control:open-function-after-connect]")
    func functionAndMenuWordOpenAfterTheConnection() async throws {
        let phone = try await SessionPhone.start()
        phone.store.openMac(phone.studio, at: .function(.zoom))
        try await phone.wait("the function") { phone.store.firstScreen.arrived == .zoom }
        phone.store.openMac(phone.laptop, at: .menus(word: "save"))
        try await phone.wait("the search") { phone.store.menus.isSheetPresented }
        #expect(phone.store.menus.word == "save")
        await phone.stop()
    }
}

@MainActor
private extension SessionPhone {
    static func start(wantsVetroDisplay: Bool) async throws -> Self {
        let phone = try await start()
        if wantsVetroDisplay {
            var choice = DeviceDisplayChoice.firstUse(isPad: false)
            choice.isOn = true
            DeviceDisplayPreference.save(choice, hostKey: phone.studio.publicKeyHex, to: phone.defaults)
        }
        return phone
    }

    func openSessionWithWindows() async throws {
        store.openMac(studio)
        try await waitForList()
        try await answerList([window(501, "Notes", app: "Editor", revision: 1)], revision: 1)
        try await wait("the windows") { store.firstScreen.windows[studio.publicKeyHex] != nil }
    }

    func window(_ id: UInt32, _ title: String, app: String, revision: UInt64) throws -> WindowDescriptor {
        try WindowDescriptor(
            identity: WindowIdentity(windowID: id, ownerPID: 9, catalogRevision: revision),
            title: title,
            applicationName: app,
            bundleID: "com.example.\(app.lowercased())",
            availability: .visible
        )
    }

    func lockState(isLocked: Bool) -> ControlMessage {
        .hostLockState(HostLockStatePayload(
            isScreenLocked: isLocked,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        ))
    }

    func waitForList() async throws {
        try await wait("the request for the windows") { store.displayFocusState.pendingWindowListRequestID != nil }
        try await wait("the picture") { store.readyInputSurfaceRevision != nil }
    }

    func answerList(_ windows: [WindowDescriptor], revision: UInt64) async throws {
        let id = try #require(store.displayFocusState.pendingWindowListRequestID)
        try await receive(.windowList(requestID: id, catalogRevision: revision, windows: windows))
    }

    func answerFocus(rejection: SurfaceRejectionReason?) async throws {
        let id = try #require(store.displayFocusState.pendingRequestID)
        let info = try makeDisplayInfo(id: 1, width: 320, height: 180)
        try await receive(.surfaceChanged(SurfaceOutcome(
            requestID: id,
            surfaceRevision: 1,
            surface: .display(info),
            rejection: rejection
        )))
    }

    func lists() async -> [UUID] {
        await sentMessages().compactMap { if case let .listWindows(id) = $0 { id } else { nil } }
    }

    func focused() async -> [WindowIdentity] {
        await sentMessages().compactMap { if case let .focusWindow(_, identity) = $0 { identity } else { nil } }
    }

    func displayRequests() async -> [VirtualDisplayRequest?] {
        await shelf.last?.displayRequests ?? []
    }
}
