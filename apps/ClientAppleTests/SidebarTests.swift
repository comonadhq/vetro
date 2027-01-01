import CoreProtocol
import Foundation
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("The first screen on iPad", .serialized)
struct SidebarTests {
    @Test("The Mac of the last Session shows first, and a tap shows a Mac [control:ipad-shown-mac]")
    func lastSessionAndATapSelectTheMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        try await phone.save(phone.laptop.updatingLastConnected(1_800_000_500))
        await store.loadPairedHosts()
        #expect(store.shownMac?.hostName == "MacBook Pro")

        store.showMac(phone.studio)
        #expect(store.shownMac?.hostName == "Studio Mac")
        #expect(store.openPage == nil)
        #expect(store.pendingConnectAttempt == nil)

        try await store.connect(to: phone.laptop)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        store.showMac(phone.studio)
        #expect(store.openPage == .macDetails(phone.studio))
        store.openPage = nil
        await store.disconnect(reason: "user disconnected")
        #expect(store.shownMac?.hostName == "MacBook Pro")

        await store.removeHost(phone.laptop)
        #expect(store.shownMac?.hostName == "Studio Mac")
        #expect(store.firstScreen.chosenMac == nil)
    }

    @Test("A Mac in Help shows on the page behind, and opens no second page [control:ipad-help-mac]")
    func helpShowsTheMacOnItsPage() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.open(.macDetails(phone.laptop))
        #expect(store.openPage == .macDetails(phone.laptop))
        store.openPage = nil

        store.firstScreen.hasSidebar = true
        store.open(.macDetails(phone.studio))
        #expect(store.openPage == nil)
        #expect(store.shownMac?.hostName == "Studio Mac")

        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        phone.shelf.holdNext()
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the held page") { store.sessionPage == .held }
        store.open(.macDetails(phone.studio))
        #expect(store.openPage == .macDetails(phone.studio))
        await phone.stop()
    }

    @Test("A connection selects its Mac, and its problem stays with it [control:ipad-problem-place]")
    func problemStaysWithItsMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        store.showMac(phone.studio)
        store.lastErrorMessage = "The Mac did not answer in time. Make sure that it is awake."
        store.showMac(phone.studio)
        #expect(store.lastErrorMessage != nil)
        store.showMac(phone.laptop)
        #expect(store.lastErrorMessage == nil)

        store.openMac(phone.studio)
        try await phone.wait("the attempt") { store.pendingConnectAttempt != nil || store.connectionState.isConnected }
        #expect(store.shownMac?.hostName == "Studio Mac")
        try await phone.wait("the Session") { store.connectionState.isConnected }
        store.firstScreen.chosenMac = phone.laptop.publicKeyHex
        await store.disconnect(reason: "user disconnected")
        #expect(store.shownMac?.hostName == "Studio Mac")
    }

    @Test("A card shows on the page of its Mac, and in the list of an iPhone [control:ipad-card-place]")
    func cardShowsOnThePageOfItsMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        #expect(store.notices(onPageOf: nil).isEmpty)

        phone.shelf.holdNext()
        store.openMac(phone.studio)
        try await phone.wait("the attempt") { await phone.shelf.last?.hasVisitorAtGate == true }
        #expect(store.notices(onPageOf: phone.studio) == [.connecting])
        #expect(store.notices(onPageOf: phone.laptop).isEmpty)
        #expect(store.notices(onPageOf: nil) == [.connecting])
        #expect(store.activity(of: phone.studio) == "Connecting")
        #expect(store.activity(of: phone.laptop) == nil)
        #expect(MacState.checking.spokenLine(during: store.activity(of: phone.studio)) == "Connecting")
        store.showMac(phone.laptop)
        #expect(!store.hasNoticeOnAnotherPage(phone.studio))
        try await store.cancelPendingConnect(token: #require(store.pendingConnectAttempt?.token))

        store.pendingWakeAttempt = PendingWakeAttempt(
            id: UUID(),
            hostPublicKeyHex: phone.studio.publicKeyHex,
            hostName: phone.studio.hostName
        )
        #expect(store.notices(onPageOf: phone.studio) == [.waking])
        #expect(store.notices(onPageOf: phone.laptop).isEmpty)
        #expect(store.line(of: phone.studio) == "Waking")
        #expect(!store.hasNoticeOnAnotherPage(phone.studio))
        store.cancelPendingWake()

        store.failoverTargetHost = phone.studio
        store.failoverStatus = .reconnecting(hostName: phone.studio.hostName, activeRoute: nil, cycle: 1, maxCycles: 5)
        #expect(store.activity(of: phone.studio) == "Reconnecting…")
        #expect(store.activity(of: phone.laptop) == nil)
        store.failoverStatus = .reconnectingAfterHostUpdate(
            hostName: phone.studio.hostName, targetVersion: "1.0", cycle: 1, maxCycles: 10
        )
        #expect(store.isReconnecting(to: phone.studio))
        store.failoverStatus = .waitingForNetwork(hostName: phone.studio.hostName)
        #expect(!store.isReconnecting(to: phone.studio))
        #expect(store.notices(onPageOf: phone.studio) == [.reconnection])
        #expect(store.notices(onPageOf: phone.laptop).isEmpty)
        #expect(store.hasNoticeOnAnotherPage(phone.studio))
        #expect(!store.hasNoticeOnAnotherPage(phone.laptop))
        store.cancelFailover()

        store.lastErrorMessage = "This device couldn’t remove the Mac. Unlock this device, then try again."
        #expect(store.notices(onPageOf: phone.studio) == [.problem])
        #expect(store.notices(onPageOf: phone.laptop) == [.problem])
    }

    @Test("A widget during a Session shows the Mac that it opens [control:ipad-widget-mac]")
    func widgetDuringASessionShowsItsMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        try await store.connect(to: phone.laptop)
        try await phone.wait("the Session") { store.connectionState.isConnected }

        phone.shelf.holdNext()
        let studio = WidgetHostSnapshot.stableHostID(forPublicKeyHex: phone.studio.publicKeyHex)
        _ = store.submitSurfaceLaunchNonBlocking(target: .host(studio), source: .widgetURL)
        try await phone.wait("the end of the Session") {
            await phone.shelf.last?.hasVisitorAtGate == true && !store.connectionState.isConnected
        }
        #expect(store.shownMac?.hostName == "Studio Mac")
        #expect(store.notices(onPageOf: store.shownMac) == [.connecting, .returnToMac])

        let end = EndedSession(end: .networkFailed, macName: "Studio Mac", hostPublicKeyHex: nil)
        #expect(end.spokenSentence == "Studio Mac, The connection failed. Check the network, then try again.")
        try await store.cancelPendingConnect(token: #require(store.pendingConnectAttempt?.token))
        #expect(store.shownMac?.hostName == "Studio Mac")
    }

    @Test("A tap on another Mac keeps the card, and the way back shows it [control:ipad-card-kept]")
    func tapOnAnotherMacKeepsTheCard() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        store.showMac(phone.studio)
        store.showSessionEnd(.macAppClosed, of: phone.studio)
        #expect(store.notices(onPageOf: store.shownMac) == [.ended])
        #expect(store.endOnAnotherPage == nil)

        store.showMac(phone.laptop)
        #expect(store.notices(onPageOf: store.shownMac).isEmpty)
        #expect(store.hasNoticeOnAnotherPage(phone.studio))
        #expect(store.endOnAnotherPage?.spokenSentence == "Vetro closed on Studio Mac.")
        #expect(store.notices(onPageOf: nil) == [.ended])

        store.showMac(phone.studio)
        #expect(store.notices(onPageOf: store.shownMac) == [.ended])
        #expect(!store.hasNoticeOnAnotherPage(phone.studio))

        let work = try #require(await store.createDeviceGroup(named: "Work"))
        await store.assignHost(phone.laptop, toGroupID: work.id)
        store.selectedGroupID = work.id
        store.showSessionEnd(.macAppClosed, of: phone.studio)
        #expect(store.macsInTheSidebar.map(\.hostName).sorted() == ["MacBook Pro", "Studio Mac"])
        store.dismissCard()
        #expect(store.macsInTheSidebar.map(\.hostName) == ["MacBook Pro"])
        store.showSessionEnd(.macAppClosed, of: phone.studio)

        await store.removeHost(phone.studio)
        #expect(store.notices(onPageOf: store.shownMac).isEmpty)
    }

    @Test("A group filters the list, and the selected Mac stays on the page [control:ipad-group]")
    func groupKeepsTheSelectedMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.firstScreen.hasSidebar = true
        let work = try #require(await store.createDeviceGroup(named: "Work"))
        let empty = try #require(await store.createDeviceGroup(named: "Empty"))
        await store.assignHost(phone.laptop, toGroupID: work.id)

        try await phone.save(phone.studio.updatingLastConnected(1_800_000_500))
        await store.loadPairedHosts()
        store.selectedGroupID = work.id
        #expect(store.shownMac?.hostName == "Studio Mac")
        store.selectedGroupID = empty.id
        #expect(store.shownMac?.hostName == "Studio Mac")

        store.selectedGroupID = work.id
        let laptop = try #require(store.pairedHosts.first { $0.hostName == "MacBook Pro" })
        store.showMac(laptop)
        await store.assignHost(laptop, toGroupID: nil)
        #expect(store.shownMac?.hostName == "MacBook Pro")
        store.showMac(phone.studio)
        #expect(store.shownMac?.hostName == "Studio Mac")
        #expect(store.selectedGroupID == work.id)
    }

    @Test("Return opens the shown Mac only when nothing else can take it [control:ipad-return-rule]")
    func returnWaitsForOtherPages() async throws {
        let store = try await SessionPhone.start().store
        #expect(store.takesReturn(isTyping: false, isAsking: false))
        #expect(!store.takesReturn(isTyping: true, isAsking: false))
        #expect(!store.takesReturn(isTyping: false, isAsking: true))
        store.openPage = .settings
        #expect(!store.takesReturn(isTyping: false, isAsking: false))
        store.openPage = nil
        await store.setModalPresented(true)
        #expect(!store.takesReturn(isTyping: false, isAsking: false))
    }

    @Test("Without the sidebar, Mac Details opens as a page [control:ipad-narrow-window]", arguments: [
        (true, UIUserInterfaceSizeClass.regular, true),
        (true, .compact, false),
        (false, .regular, false)
    ])
    func narrowWindowKeepsTheList(
        isPad: Bool,
        width: UIUserInterfaceSizeClass,
        hasSidebar: Bool
    ) async throws {
        let phone = try await SessionPhone.start()
        let size = isPad ? CGSize(width: 1032, height: 1376) : CGSize(width: 402, height: 874)
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(
                store: phone.store,
                isPadOverride: isPad,
                observesHardwareInput: false
            ))
            root.traitOverrides.horizontalSizeClass = width
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await phone.wait("the first layout") { phone.store.firstScreen.hasSidebar == hasSidebar }

            phone.store.showMac(phone.laptop)
            #expect((phone.store.openPage == nil) == hasSidebar)
            #expect((phone.store.firstScreen.chosenMac == phone.laptop.publicKeyHex) == hasSidebar)
            let sheet = phone.store.openPage

            root.traitOverrides.horizontalSizeClass = .regular
            window.layoutIfNeeded()
            try await phone.wait("the wide window") { phone.store.firstScreen.hasSidebar == isPad }
            #expect(!isPad || phone.store.shownMac?.hostName == "MacBook Pro")
            #expect(phone.store.openPage == sheet)
            phone.store.openPage = nil
        }
    }

    @Test("A new icon shows at once in each place [control:ipad-icon]")
    func newIconShowsAtOnce() async throws {
        let phone = try await SessionPhone.start()
        #expect(phone.store.icon(of: phone.laptop) == .laptop)
        let hasChanged = AtomicBox(false)
        withObservationTracking {
            _ = phone.store.icon(of: phone.laptop)
        } onChange: {
            hasChanged.set(true)
        }
        phone.store.changeIcon(of: phone.laptop, to: .studio)
        #expect(hasChanged.get())
        #expect(phone.store.icon(of: phone.laptop) == .studio)
        #expect(MacDeviceKind.resolve(for: phone.laptop) == .studio)
        await phone.store.removeHost(phone.laptop)
        #expect(phone.store.firstScreen.icons.isEmpty)
        #expect(MacDeviceKind.resolve(for: phone.laptop) == .laptop)
    }

    @Test("The page of a Mac keeps its words whole in a narrow column [control:ipad-page-words]", arguments: [
        (DynamicTypeSize.large, CGSize(width: 424, height: 1100), false),
        (.large, CGSize(width: 424, height: 1100), true),
        (.large, CGSize(width: 1000, height: 1000), false),
        (.accessibility5, CGSize(width: 364, height: 1700), false),
        (.accessibility5, CGSize(width: 303, height: 1700), false)
    ])
    func pageKeepsItsWords(textSize: DynamicTypeSize, size: CGSize, needsCloudflare: Bool) async throws {
        let phone = try await SessionPhone.start()
        let mac = SessionPhone.mac("MacBook Pro", key: "c", endpoint: "cf://studio.example.com")
        let sheet = try phone.window(501, "Trip Plan", app: "Google Chrome", revision: 1)
        phone.store.firstScreen.windows[mac.publicKeyHex] = RecentWindows(
            all: [RecentWindow(sheet)],
            frontApp: nil,
            atUnixSeconds: phone.clock.now
        )
        phone.store.restoreMacFacts()
        if needsCloudflare {
            phone.store.firstScreen.missedChecks[mac.publicKeyHex] = MissedMacChecks(
                count: 1,
                reason: .needsSignIn,
                atUnixSeconds: phone.clock.now
            )
        }
        phone.store.wakeEntitlementStatusProvider = { .missing }
        let page = MacPageView(
            store: phone.store,
            host: mac,
            isTyping: false,
            onOpen: { _ in },
            onOpenTailnetSignIn: { _ in }
        ).environment(\.dynamicTypeSize, textSize)

        let words = try await recognizeRenderedLines(in: page, size: size, style: .light)
            .flatMap { $0.text.split(separator: " ").map(String.init) }

        for word in ["MacBook", "Trip", "Plan", "Google", "Chrome"] + (size.width > 424 ? ["symbol."] : []) {
            #expect(words.contains(word), "\(word) in \(words)")
        }
        #expect(words.contains("Connect") == !needsCloudflare, "\(words)")
    }
}

@MainActor
@Suite("Mac navigation on both phone screens", .serialized)
struct MacNavigationTests {
    @Test("The list has the left half beside a fold, and the lower part of a flat one [control:ipad-list-fold]")
    func navigationClearsTheFold() throws {
        func layout(_ size: CGSize, crease: CGRect? = nil) -> MacNavigation? {
            MacNavigation(
                size: size,
                bottomInset: 0,
                division: crease.map { FoldDivisionRegion(frame: $0, isActive: true) },
                isPad: false,
                isRegular: true,
                largeText: false
            )
        }
        #expect(layout(CGSize(width: 678, height: 466)) == nil)
        #expect(layout(CGSize(width: 874, height: 402)) == nil)
        let open = CGSize(width: 951, height: 669)
        let fold = CGRect(x: 450, y: 0, width: 21, height: 669)
        let beside = try #require(layout(open, crease: fold))
        #expect(beside.width == 444)
        #expect(beside.height == nil)
        #expect(beside.gap == 33)
        let across = CGRect(x: 0, y: 465, width: 669, height: 21)
        let lower = try #require(layout(CGSize(width: 669, height: 951), crease: across))
        #expect(lower.height == 459)
        #expect(lower.width == nil)
        #expect(lower.gap == 33)
    }

    @Test("The list stands left of the page of the Mac, for each hand [control:ipad-list-left]", arguments: [
        CGSize(width: 1032, height: 1376), CGSize(width: 1376, height: 1032), CGSize(width: 1194, height: 834)
    ], [false, true])
    func listStandsLeftOfThePage(size: CGSize, isLeftHanded: Bool) async throws {
        let phone = try await SessionPhone.start()
        phone.store.setLeftHanded(isLeftHanded)
        phone.store.showMac(phone.studio)
        let screen = WorkspaceRootView(store: phone.store, isPadOverride: true)
            .environment(\.horizontalSizeClass, .regular)

        let lines = try await recognizeRenderedLines(in: screen, size: size, style: .light) {
            phone.store.firstScreen.hasSidebar
        }
        let list = try #require(lines.first { $0.text.contains("MacBook Pro") }, "\(lines)")
        let button = try #require(lines.first { $0.text == "Connect" }, "\(lines)")
        let name = try #require(
            lines.filter { $0.text.contains("Studio Mac") && !$0.text.contains("Ways") }
                .max { $0.height < $1.height },
            "\(lines)"
        )
        #expect(list.midX * size.width < 320)
        #expect(name.midX * size.width > 320)
        #expect(button.midX > 0.85)
        #expect(abs(button.midYFromTop - name.midYFromTop) * size.height < 24)
    }

    @Test("An open phone shows the selected Mac beside navigation and the cover keeps the selection")
    func changingPanelsKeepsTheSelectedMac() async throws {
        let phone = try await SessionPhone.start()
        let inner = CGRect(x: 0, y: 0, width: 669, height: 951)
        try await TestWindowLease.withWindow(frame: inner) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: phone.store, isPadOverride: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(timeout: .seconds(3), label: "the inner display") {
                phone.store.firstScreen.hasSidebar
            }
            try #require(phone.store.firstScreen.hasSidebar)
            phone.store.showMac(phone.laptop)
            #expect(phone.store.openPage == nil)
            window.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
            window.layoutIfNeeded()
            try await phone.wait("the cover display") { !phone.store.firstScreen.hasSidebar }
            window.frame = inner
            window.layoutIfNeeded()
            try await phone.wait("the inner display again") { phone.store.firstScreen.hasSidebar }
            #expect(phone.store.shownMac?.publicKeyHex == phone.laptop.publicKeyHex)
            #expect(phone.store.openPage == nil)
            #expect(!phone.store.connectionState.isConnected)
        }
    }
}
