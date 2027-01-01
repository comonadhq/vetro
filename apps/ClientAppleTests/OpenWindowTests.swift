import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("A tap opens a window, a function or the menus of a Mac", .serialized)
struct OpenWindowTests {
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
        await phone.shelf.last?.answerWindows([11])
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
            ? "The Mac cannot show this window now. Choose another window in Windows."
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

    @Test("A Mac that still waits for its first picture opens the window [control:open-window-no-picture]")
    func waitForThePictureKeepsTheWish() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        let welcome = WelcomePayload(hostName: "Mac", displays: [], inputEnabled: false, features: .v1Baseline)
        try phone.shelf.answerNext(with: [WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(welcome).encode()
        )])
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.wait("the request for the windows") {
            phone.store.displayFocusState.pendingWindowListRequestID != nil
        }
        try await phone.receive(.inputBlock(.screenRecordingMissing))
        try await phone.wait("the reason") { phone.store.inputBlockReason == .screenRecordingMissing }

        try await phone.answerList([notes], revision: 9)
        try await phone.wait("the window") { await phone.focused() == [notes.identity] }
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

        phone.shelf.holdNext()
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.wait("the held connection") { await phone.shelf.last?.hasVisitorAtGate == true }
        let token = try #require(phone.store.pendingConnectAttempt?.token)
        await phone.store.cancelPendingConnect(token: token, reason: "test")
        #expect(phone.store.firstScreen.wanted == nil)
        await phone.shelf.last?.openGate()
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

    @Test("With App Lock on, an unlock from the phone opens the tapped window [control:open-window-phone-unlock]")
    func unlockFromThePhoneOpensTheWindow() async throws {
        let phone = try await SessionPhone.start(isLocked: true)
        let store = phone.store
        #expect(await store.unlockWithFaceID())
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.wait("the lock of the Mac") { store.inputBlockReason == .screenLocked }

        store.macUnlockState.isAuthenticating = true
        _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [])
        store.macUnlockState.isAuthenticating = false
        store.endBiometricPrompt(ownerApproved: true)
        #expect(!store.faceIDLockController.shouldBlockVideoFrames)
        try await phone.receive(phone.lockState(isLocked: false))
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the unlock of the Mac") { store.inputBlockReason == nil }

        await store.handleScenePhaseChange(.active)
        try await phone.wait("the next list") { await phone.lists().count >= 2 }
        try await phone.answerList([notes], revision: 10)
        try await phone.wait("the window") { await phone.focused().count == 1 }
        await phone.stop()
    }

    @Test("After App Lock ends the wait, the saved Vetro Display returns [control:open-window-lock-display]")
    func savedDisplayReturnsAfterAppLock() async throws {
        let phone = try await SessionPhone.start(wantsVetroDisplay: true, isLocked: true)
        #expect(await phone.store.unlockWithFaceID())
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        #expect(!phone.store.deviceDisplay.isFirstRequestDue)
        _ = phone.store.applyScenePhaseChangeSynchronously(.background, targetWindows: [])
        #expect(phone.store.firstScreen.wanted == nil)
        #expect(phone.store.deviceDisplay.isFirstRequestDue)
        await phone.stop()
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
        _ = store.applyScenePhaseChangeSynchronously(.background, targetWindows: [])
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

    @Test("Unlock Mac says that the Mac is not locked, until it locks [control:unlock-open-mac]")
    func unlockSaysThatTheMacIsNotLocked() async throws {
        let phone = try await SessionPhone.start()
        try await phone.store.connect(to: phone.studio)
        try await phone.waitForList()
        await phone.store.showMacLock()
        let notice: LocalizedStringResource = "The Mac is not locked. You can use it now."
        #expect(phone.store.macUnlockState.noticeMessage == notice && !phone.store.macUnlockState.isFailureNotice)
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        #expect(phone.store.takeWords(in: place)?.contains(String(localized: notice)) == true)

        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.wait("the lock") { phone.store.inputBlockReason == .screenLocked }
        #expect(phone.store.macUnlockState.noticeMessage == nil)
        await phone.store.showMacLock()
        #expect(phone.store.macUnlockState.noticeMessage == nil)
        await phone.stop()
    }

    @Test("With an older Mac app, Unlock Mac says nothing about the lock [control:unlock-older-mac]")
    func unlockOfAnOlderMacSaysNothingAboutTheLock() async throws {
        let phone = try await SessionPhone.start()
        try phone.nextMacHasAnOlderApp()
        try await phone.store.connect(to: phone.studio)
        try await phone.wait("the Session") { phone.store.connectionState.isConnected }
        await phone.store.showMacLock()
        #expect(phone.store.macUnlockState.noticeMessage?.key == FunctionBlock.olderMacApp.text)
        await phone.stop()
    }

    @Test("A page that the person opens during the connection stays alone [control:open-function-one-page]")
    func openPageWinsOverAWaitingPlace() async throws {
        let store = try await SessionPhone.start().store
        for target in [MacTarget.menus(word: "save"), .function(.zoom)] {
            let token = UUID()
            store.firstScreen.wanted = WantedPlace(connectToken: token, target: target)
            store.openPage = .settings
            await store.openWantedPlace(token: token)
            #expect(store.firstScreen.wanted == nil)
            #expect(store.firstScreen.arrived == nil)
            #expect(!store.menus.isSheetPresented)
        }
    }
}

extension OpenWindowTests {
    @Test("A lost link before the unlock of the Mac keeps the tapped window [control:open-window-lost-link]")
    func lostLinkKeepsTheWindow() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.wait("the lock") { phone.store.inputBlockReason == .screenLocked }
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the next Session") {
            phone.shelf.count == 2 && phone.store.connectionState.isConnected
        }

        try await phone.receive(phone.lockState(isLocked: true))
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.wait("the lock after the return") { phone.store.inputBlockReason == .screenLocked }
        try await phone.wait("the list after the return") { await !phone.lists().isEmpty }
        try await phone.answerList([], revision: 1)
        try await phone.wait("the empty list") { phone.store.displayFocusState.windowCatalogRevision == 1 }
        let asked = await phone.lists().count
        try await phone.receive(phone.lockState(isLocked: false))
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the list after the unlock") { await phone.lists().count > asked }
        let present = try phone.window(501, "Notes", app: "Editor", revision: 2)
        try await phone.answerList([present], revision: 2)
        try await phone.wait("the window") { await phone.focused() == [present.identity] }
        await phone.stop()
    }

    @Test("A second drop during the first messages keeps the tapped window [control:open-window-second-drop]")
    func secondDropKeepsTheWindow() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        phone.shelf.holdNext()
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the second dial") { phone.shelf.count == 2 }
        let second = try #require(phone.shelf.last)
        await second.armStall { if case .clientActivity = $0 { true } else { false } }
        await second.openGate()
        try await phone.wait("the first messages") { await second.isWriteStalled }
        #expect(phone.store.connectionState.isConnected)
        await second.simulateDrop()
        try await phone.wait("the third Session") {
            phone.shelf.count == 3 && phone.store.connectionState.isConnected
        }
        try await phone.wait("the list of the third Session") { await !phone.lists().isEmpty }
        let present = try phone.window(501, "Notes", app: "Editor", revision: 2)
        try await phone.answerList([present], revision: 2)
        try await phone.wait("the window") { await phone.focused() == [present.identity] }
        await phone.stop()
    }

    @Test("An end with no reconnection forgets the tapped window [control:open-window-real-end]", arguments: [
        false, true
    ])
    func realEndForgetsTheWindow(stopsTheTries: Bool) async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        if stopsTheTries {
            phone.shelf.holdNext()
            await phone.shelf.last?.simulateDrop()
            try await phone.wait("the tries") { phone.store.failoverStatus.isReconnecting }
            #expect(phone.store.firstScreen.wanted?.window == RecentWindow(notes))
            phone.store.stopReconnecting()
            #expect(phone.store.firstScreen.wanted == nil)
            await phone.shelf.last?.openGate()
        } else {
            try await phone.receive(.revokeSession(reason: .hostStopped))
            try await phone.wait("the end") { phone.store.endedSession != nil }
            try await phone.wait("the end of the wish") { phone.store.firstScreen.wanted == nil }
        }
        await phone.stop()
    }

    @Test("A Mac that refuses its first picture ends the wait for a window [control:open-window-refused-picture]")
    func refusedPictureEndsTheWish() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        let welcome = WelcomePayload(hostName: "Mac", displays: [], inputEnabled: false, features: .v1Baseline)
        try phone.shelf.answerNext(with: [WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(welcome).encode()
        )])
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.wait("the request for the windows") {
            phone.store.displayFocusState.pendingWindowListRequestID != nil
        }
        try await phone.receive(.inputBlock(.screenRecordingMissing))
        try await phone.receive(.surfaceChanged(.unavailable(.screenRecordingDenied)))
        try await phone.wait("the end of the wish") { phone.store.firstScreen.wanted == nil }
        await phone.stop()
    }

    @Test("After a late first picture, the phone reads the windows again [control:open-window-late-picture]")
    func latePictureReadsTheWindows() async throws {
        let phone = try await SessionPhone.start()
        phone.store.openMac(phone.studio)
        try await phone.waitForList()
        try await phone.answerList([], revision: 1)
        let lists = await phone.lists().count
        try await phone.receive(.inputBlock(.screenRecordingMissing))
        try await phone.wait("the reason") { phone.store.inputBlockReason == .screenRecordingMissing }
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the next list") { await phone.lists().count == lists + 1 }
        await phone.stop()
    }
}
