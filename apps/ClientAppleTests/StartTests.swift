import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Vetro starts the way the person wants", .serialized)
struct StartTests {
    @Test("Each choice and each last view give one screen [control:start-setup-table]", arguments: [false, true])
    func eachChoiceGivesOneScreen(isPad: Bool) {
        let split = ScreenSetup(model: .touch, view: .split, isKeyboardShown: false)
        let full = ScreenSetup(model: .pointer, view: .full, isKeyboardShown: true)
        let first = ScreenSetup.firstUse(isPad: isPad)
        for last in [nil, split, full] {
            let base = last ?? first
            #expect(StartSetup().screen(lastUsed: last, isPad: isPad) == base)
            for (finger, model) in [(StartFinger.pointer, ScreenModel.pointer), (.touch, .touch)] {
                let screen = StartSetup(finger: finger).screen(lastUsed: last, isPad: isPad)
                #expect(screen == ScreenSetup(model: model, view: base.view, isKeyboardShown: base.isKeyboardShown))
            }
            let toSplit = StartSetup(view: .split).screen(lastUsed: last, isPad: isPad)
            #expect(toSplit.view == .split)
            #expect(toSplit.isKeyboardShown == (base.view == .split ? base.isKeyboardShown : !isPad))
            let toFull = StartSetup(view: .full).screen(lastUsed: last, isPad: isPad)
            #expect(toFull == ScreenSetup(
                model: base.model,
                view: .full,
                isKeyboardShown: base.view == .full && base.isKeyboardShown
            ))
        }
    }

    @Test("A set start applies to each Session, and a Mac can have its own [control:start-every-session]")
    func startAppliesToEachSession() async throws {
        let phone = try await SessionPhone.start()
        phone.store.changeStart { choices in
            choices.setup.view = .full
            choices.macs[phone.studio.publicKeyHex] = MacStart(finger: .touch)
        }
        for _ in 0 ..< 2 {
            try await phone.store.connect(to: phone.studio)
            try await phone.wait("the Session") { phone.store.connectionState.isConnected }
            #expect(phone.store.screenSetup.view == .full)
            #expect(phone.store.screenSetup.model == .touch)
            phone.store.selectScreenTool(.split)
            phone.store.selectScreenTool(.pointer)
            await phone.store.disconnect(reason: "user disconnected")
        }
        phone.store.changeStart { $0.macs[phone.studio.publicKeyHex] = MacStart(view: .split) }
        #expect(phone.store.startChoices.setup(of: phone.studio.publicKeyHex).view == .split)
        #expect(phone.store.startChoices.setup(of: phone.laptop.publicKeyHex).view == .full)
        phone.store.changeStart { $0.macs[phone.studio.publicKeyHex] = MacStart() }
        #expect(phone.store.startChoices.setup(of: phone.studio.publicKeyHex) == phone.store.startChoices.setup)
    }

    @Test("A reconnection keeps the view that the person selected [control:start-reconnect-keeps]")
    func reconnectionKeepsTheView() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        phone.store.changeStart { $0.setup.view = .full }
        try await phone.store.connect(to: phone.studio)
        try await phone.wait("the Session") { phone.store.connectionState.isConnected }
        phone.store.selectScreenTool(.split)
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the reconnection") {
            phone.shelf.count == 2 && phone.store.connectionState.isConnected
        }
        #expect(phone.store.screenSetup.view == .split)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A keyboard opens the full picture, and Split View returns without it [control:start-hardware-full]",
        arguments: [
            (true, true, ScreenView.full),
            (false, true, .full),
            (true, false, .full),
            (false, false, .split)
        ]
    )
    func keyboardOpensTheFullPicture(hasKeyboard: Bool, isPad: Bool, view: ScreenView) async throws {
        let phone = try await SessionPhone.start()
        phone.store.changeStart { $0.setup.view = .split }
        phone.store.hardwareChanged(hasInput: true, hasKeyboard: hasKeyboard, isPad: isPad)
        phone.store.startScreen(isPad: isPad)
        #expect(phone.store.screenSetup.view == view)
        phone.store.hardwareChanged(hasInput: false, hasKeyboard: false, isPad: isPad)
        #expect(phone.store.screenSetup.view == .split)
    }

    @Test("A Mac that is paired again gets a first Session [control:start-forget-mac]")
    func removedMacLeavesNoStart() async throws {
        let phone = try await SessionPhone.start()
        let key = phone.studio.publicKeyHex
        phone.store.changeStart { choices in
            choices.open = .mac(publicKeyHex: key)
            choices.macs[key] = MacStart(view: .full)
        }
        ScreenSetupPreference.save(
            ScreenSetup(model: .touch, view: .full, isKeyboardShown: false),
            hostKey: key,
            to: phone.defaults
        )
        MacDeviceKind.save(.mini, for: phone.studio)
        await phone.store.removeHost(phone.studio)
        #expect(StartPreference.load(from: phone.defaults) == StartChoices())
        #expect(ScreenSetupPreference.load(hostKey: key, from: phone.defaults) == nil)
        #expect(MacDeviceKind.resolve(for: phone.studio) == .studio)
    }

    @Test("One sentence says what happens for each set of choices [control:start-sentence-table]")
    func sentenceSaysWhatHappens() {
        func sentence(_ open: StartOpen, _ finger: StartFinger, _ view: StartView, isPad: Bool = false) -> String {
            let sentence = StartSentence(setup: StartSetup(finger: finger, view: view), isPad: isPad)
            let macName = open == .mac(publicKeyHex: "a") ? "Studio Mac" : nil
            return String(localized: sentence.opening(open, macName: macName))
        }
        #expect(sentence(.lastUsed, .lastUsed, .lastUsed)
            == "If you left a Mac open, Vetro opens it in the last view (full picture with a hardware keyboard or in "
            + "landscape), and your finger works as it did last time.")
        #expect(sentence(.list, .touch, .lastUsed, isPad: true)
            == "Vetro shows your Macs first, a Mac opens in the last view (full picture with a hardware keyboard or a "
            + "mouse), and your finger touches the Mac screen.")
        #expect(sentence(.list, .touch, .full)
            ==
            "Vetro shows your Macs first, a Mac opens with the full picture, and your finger touches the Mac screen.")
        #expect(sentence(.mac(publicKeyHex: "a"), .pointer, .split)
            == "Vetro opens Studio Mac in Split View (full picture with a hardware keyboard or in landscape), "
            + "and your finger moves the pointer.")
        #expect(sentence(.mac(publicKeyHex: "a"), .pointer, .split, isPad: true)
            == "Vetro opens Studio Mac in Split View (full picture with a hardware keyboard or a mouse), "
            + "and your finger moves the pointer.")
        let own = StartSentence(setup: StartSetup(finger: .touch, view: .full), isPad: false).of("Studio Mac")
        #expect(String(localized: own) ==
            "Studio Mac opens with the full picture, and your finger touches the Mac screen.")
        let all = [StartOpen.lastUsed, .list, .mac(publicKeyHex: "a")].flatMap { open in
            StartFinger.allCases.flatMap { finger in StartView.allCases.map { sentence(open, finger, $0) } }
        }
        #expect(Set(all).count == 27)

        var choices = StartChoices(open: .mac(publicKeyHex: "a"), setup: StartSetup(finger: .pointer, view: .split))
        choices.macs["a"] = MacStart(finger: .touch, view: .full)
        #expect(choices.firstSetup == StartSetup(finger: .touch, view: .full))
        choices.open = .list
        #expect(choices.firstSetup == choices.setup)
    }

    @Test("Vetro opens the Mac that the person left open, one time for each launch [control:start-open-left-mac]")
    func opensTheMacThatWasLeftOpen() async throws {
        let phone = try await SessionPhone.start()
        try await phone.store.connect(to: phone.studio)
        try await phone.wait("the Session") { phone.store.connectionState.isConnected }
        await phone.store.handleScenePhaseChange(.background)

        let next = try await phone.launchedAgain()
        await next.store.handleScenePhaseChange(.background)
        await next.store.handleScenePhaseChange(.active)
        await next.store.startDiscoveryAndLoad()
        try await next.wait("the left Mac") { next.store.connectionState.isConnected }
        #expect(next.store.activeConnectedHostPublicKeyHex == phone.studio.publicKeyHex)
        await next.store.startDiscoveryAndLoad()
        #expect(next.shelf.count == 1)

        let afterACrash = try await next.launchedAgain()
        await afterACrash.store.startDiscoveryAndLoad()
        #expect(afterACrash.store.surfaceLaunchCoordinator.state.nextSequence == 1)

        await next.store.disconnect(reason: "user disconnected")
        await next.store.handleScenePhaseChange(.background)
        let afterAnEnd = try await next.launchedAgain()
        await afterAnEnd.store.startDiscoveryAndLoad()
        #expect(afterAnEnd.store.surfaceLaunchCoordinator.state.nextSequence == 1)
    }

    @Test("A Session that reconnects counts as open, also with App Lock on [control:start-reconnect-counts]")
    func reconnectingSessionCountsAsOpen() async throws {
        let phone = try await SessionPhone.start(isLocked: true)
        #expect(await phone.store.unlockWithFaceID())
        phone.store.failoverTargetHost = phone.studio
        await phone.store.handleScenePhaseChange(.inactive)
        #expect(phone.store.failoverTargetHost != nil)
        await phone.store.handleScenePhaseChange(.background)
        #expect(phone.store.failoverTargetHost == nil)
        await phone.store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == phone.studio.publicKeyHex)
    }

    @Test("A Mac that Vetro could not reach again is not a Mac that they left open [control:start-ended-tries]")
    func endedTriesLeaveNoMark() async throws {
        let phone = try await SessionPhone.start()
        phone.store.failoverTargetHost = phone.studio
        phone.store.failoverStatus = .exhausted
        await phone.store.handleScenePhaseChange(.inactive)
        await phone.store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == nil)
    }

    @Test("An early change keeps the choices that the device saved [control:start-early-change]")
    func earlyChangeKeepsTheSavedChoices() async throws {
        let phone = try await SessionPhone.start()
        phone.store.changeStart { $0.setup = StartSetup(finger: .touch, view: .full) }
        let next = try await phone.launchedAgain()
        next.store.changeStart { $0.open = .list }
        #expect(StartPreference.load(from: phone.defaults)
            == StartChoices(open: .list, setup: StartSetup(finger: .touch, view: .full)))
    }

    @Test(
        "The start never wins over a person, a lock, a plan or a widget [control:start-widget-wins]",
        arguments: StartRival.allCases
    )
    private func startNeverWins(rival: StartRival) async throws {
        let phone = try await SessionPhone.start(isLocked: rival == .appLock, hasPlan: rival != .noPlan)
        let store = phone.store
        store.changeStart { $0.open = .mac(publicKeyHex: phone.studio.publicKeyHex) }
        let laptop = WidgetHostSnapshot.stableHostID(forPublicKeyHex: phone.laptop.publicKeyHex)
        switch rival {
        case .widget: _ = store.submitSurfaceLaunchNonBlocking(target: .host(laptop), source: .widgetURL)
        case .openPage: store.openPage = .settings
        case .powerControl:
            _ = await store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: laptop, action: .lock, source: .controlCenter)
            )
        case .appLock, .noPlan: break
        }
        await store.startDiscoveryAndLoad()
        if rival == .widget {
            try await phone.wait("the widget Mac") { store.connectionState.isConnected }
            #expect(store.activeConnectedHostPublicKeyHex == phone.laptop.publicKeyHex)
        } else {
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(phone.shelf.count == (rival == .widget ? 1 : 0))
        #expect(!store.isPlanPagePresented)
        if rival == .appLock {
            #expect(await store.unlockWithFaceID())
            try await phone.wait("the Mac after the unlock") { store.connectionState.isConnected }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("A start waits for the Tailscale node, but not longer than its limit [control:start-waits-for-route]")
    func startWaitsForTheNode() async throws {
        let phone = try await SessionPhone.start()
        let far = SessionPhone.mac("Far Mac", key: "c", endpoint: "ts://far-vetro.tail1a2b3.ts.net")
        phone.store.tailnetSettings.setRemoteAccessOn(true)
        phone.store.tailnetNodeState = .stopped
        let noSignIn = ContinuousClock.now
        await phone.store.waitForRoute(to: far)
        #expect(ContinuousClock.now - noSignIn < .milliseconds(200))

        phone.store.tailnetSettings.setHasStoredSignIn(true)
        phone.store.tailnetNodeState = .starting
        phone.store.start.routeWait = .milliseconds(300)
        let begin = ContinuousClock.now
        await phone.store.waitForRoute(to: far)
        #expect(ContinuousClock.now - begin >= .milliseconds(300))

        phone.store.start.routeWait = .seconds(5)
        let waiting = Task { await phone.store.waitForRoute(to: far) }
        try await Task.sleep(for: .milliseconds(100))
        phone.store.tailnetNodeState = .signedOut(.notSignedIn)
        await waiting.value
        #expect(ContinuousClock.now - begin < .seconds(4))

        let again = ContinuousClock.now
        await phone.store.waitForRoute(to: phone.studio)
        #expect(ContinuousClock.now - again < .milliseconds(200))
    }

    @Test(
        "A launch waits for the route, and a page or a tap on a Mac ends it [control:start-launch-waits]",
        arguments: RouteRival.allCases
    )
    func launchWaitsForTheRoute(during rival: RouteRival) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let far = SessionPhone.mac("Far Mac", key: "c", endpoint: "ts://far-vetro.tail1a2b3.ts.net")
        try await phone.save(far)
        store.tailnetSettings.setRemoteAccessOn(true)
        store.tailnetSettings.setHasStoredSignIn(true)
        store.changeStart { $0.open = .mac(publicKeyHex: far.publicKeyHex) }
        store.start.routeWait = .seconds(30)
        await store.startDiscoveryAndLoad()
        store.tailnetNodeState = .starting
        try await phone.wait("the launch") { store.inFlightSurfaceLaunchToken != nil }
        try await Task.sleep(for: .milliseconds(150))
        #expect(phone.shelf.last == nil)
        #expect(store.pendingConnectAttempt == nil)

        switch rival {
        case .none:
            break
        case .page:
            store.openPage = .settings
        case .tapOnIPad:
            store.firstScreen.hasSidebar = true
            store.showMac(phone.laptop)
        }
        store.tailnetNodeState = .signedOut(.notSignedIn)
        try await phone.wait("the end of the launch") { store.inFlightSurfaceLaunchToken == nil }
        #expect(phone.shelf.count == (rival == .none ? 1 : 0))
        await phone.stop()
    }
}

enum RouteRival: CaseIterable {
    case none
    case page
    case tapOnIPad
}

private enum StartRival: CaseIterable {
    case widget
    case openPage
    case powerControl
    case appLock
    case noPlan
}
