import CoreGraphics
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
@Suite("A visit to the sample Mac", .serialized, .timeLimit(.minutes(1)))
struct SampleVisitTests {
    @Test("Keys, words and clicks change the drawn Mac with no transport [control:sample-visit-input]")
    func inputChangesTheDrawnMac() async throws {
        let (live, visit) = try await Self.open()
        let store = visit.store
        #expect(store.canUseOnScreenKeys)
        #expect(store.activeTransport == nil)
        #expect(store.visibleGuideCard != nil)

        store.tapOnScreenKey(scancode: MacKeyboardView.returnKey.scancode)
        store.tapOnScreenKey(scancode: 0x00)
        store.toggleOnScreenModifier(.shift)
        store.tapOnScreenKey(scancode: 0x00)
        #expect(visit.mac.desktop.typed == "aA")
        #expect(store.touchAndToolbar.practice?.done == [.type])

        await store.dispatchDictatedInput(.dictatedText(" and swim"), dictationEpoch: 0)
        #expect(visit.mac.desktop.typed == "aA and swim")

        let task = visit.mac.desktop.frame(ofTask: 2)
        Self.click(at: CGPoint(x: task.minX + 5, y: task.midY), in: store)
        #expect(visit.mac.desktop.done == [0, 1, 2])
        #expect(live.connectionState == .disconnected)
        #expect(live.activeTransport == nil)
    }

    @Test("A held window follows the pointer for as long as a finger holds it [control:sample-visit-hold]")
    func heldWindowStaysHeld() async throws {
        let (_, visit) = try await Self.open()
        let store = visit.store
        let start = visit.mac.desktop.frame(of: .budget)
        let grip = CGPoint(x: start.maxX - 40, y: start.minY + 20)
        store.productivity.deviceTouches.holdSign.interval = .milliseconds(5)
        Self.press(at: grip, isDown: true, in: store)
        try await Task.sleep(for: .milliseconds(100))
        Self.move(to: CGPoint(x: grip.x + 60, y: grip.y + 30), in: store)
        let moved = visit.mac.desktop.frame(of: .budget)
        #expect(abs(moved.minX - start.minX - 60) < 0.01 && abs(moved.minY - start.minY - 30) < 0.01)

        Self.press(at: CGPoint(x: grip.x + 60, y: grip.y + 30), isDown: false, in: store)
        Self.move(to: grip, in: store)
        #expect(visit.mac.desktop.frame(of: .budget) == moved)
        #expect(store.dispatchedHeldButtons.isEmpty)
    }

    @Test(
        "A finger learns what it touches: a title bar moves, a page scrolls [control:sample-visit-touch]",
        arguments: [
            (CGPoint(x: 300, y: 80), PointKind.handle), (CGPoint(x: 300, y: 500), .page), (
                CGPoint(x: 5, y: 700),
                .unknown
            )
        ]
    )
    func fingerLearnsWhatItTouches(point: CGPoint, kind: PointKind) async throws {
        let (_, visit) = try await Self.open()
        let receiver = try #require(visit.store.sampleReceiver)
        let question = try PointQuestion(
            number: 2,
            surfaceRevision: 1,
            normalizedX: Float(point.x / SampleDesktop.size.width),
            normalizedY: Float(point.y / SampleDesktop.size.height)
        )
        #expect(receiver.kind(question) == kind)
    }

    @Test("In Touch, a slide on a title bar moves its window [control:sample-visit-slide]")
    func slideMovesTheWindow() async throws {
        let (_, visit) = try await Self.open()
        let store = visit.store
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        let size = CGSize(width: 600, height: 375)
        let start = CGPoint(x: 150, y: 40)
        let touch = TrackpadTouchSample(id: 1, location: start)
        let now = store.pictureTouch.now()
        store.forwardPictureTouch(store.pictureTouchEngine.touchesBegan(
            [touch],
            at: now,
            containerSize: size,
            start: store.startPictureTouch(at: start, isPencil: false, in: size, time: now),
            cursor: &store.cursorState
        ), at: now)
        for step in 1 ... 6 {
            let time = now + Double(step) * 0.02
            let place = CGPoint(x: start.x + CGFloat(step) * 10, y: start.y)
            store.forwardPictureTouch(store.pictureTouchEngine.touchesMoved(
                [TrackpadTouchSample(id: 1, location: place)],
                at: time,
                containerSize: size,
                videoSize: SampleVisit.pictureSize,
                cursor: &store.cursorState
            ), at: time)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(visit.mac.desktop.frame(of: .tripPlan).minX > SampleDesktop.Window.tripPlan.frame.minX + 40)
    }

    @Test("A thing that the drawing cannot do says so, and the words end by themselves [control:sample-visit-notice]")
    func refusalSaysSo() async throws {
        let (_, visit) = try await Self.open()
        let store = visit.store
        Self.click(at: CGPoint(x: 600, y: 700), in: store)
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        let ending = store.messagesThatEnd(in: place)
        #expect(ending.map(\.kind) == [.surfaceNotice])
        store.triggerSystemAction(.missionControl)
        #expect(store.messagesThatEnd(in: place) == ending)
        store.endMessages(ending)
        #expect(store.messages(in: place).isEmpty)

        store.tapOnScreenKey(scancode: 0x00)
        #expect(store.messages(in: place).isEmpty)
    }

    @Test("A written line stays above a floating keyboard, also after spoken words [control:sample-visit-line]")
    func writtenLineStaysInView() async throws {
        let (_, visit) = try await Self.open()
        let store = visit.store
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: true))
        #expect(store.pictureAnchor == nil)
        await store.dispatchDictatedInput(.dictatedText("Swim"), dictationEpoch: 0)
        let first = try #require(store.pictureAnchor)
        let line = visit.mac.desktop.lastLine
        #expect(abs(first.y * SampleDesktop.size.height - line.upperBound) < 1)
        store.press(.type(MacKeyboardView.KeyCap(id: "a", label: "A", scancode: 0x00)))
        let second = try #require(store.pictureAnchor)
        #expect(second.x > first.x && second.y == first.y)
        #expect(store.screenSetup.isKeyboardShown)
    }

    @Test("A hardware keyboard writes the letter that iOS names [control:sample-visit-hardware]")
    func hardwareKeyboardWritesItsLetter() async throws {
        let (live, visit) = try await Self.open()
        let store = visit.store
        #expect(store.typeInSample("ö", modifiers: []))
        #expect(store.typeInSample("Z", modifiers: .shift))
        #expect(visit.mac.desktop.typed == "öZ")
        for key in ["\r", "\u{8}", "\t", "UIKeyInputEscape", ""] {
            #expect(!store.typeInSample(key, modifiers: []), "\(key.debugDescription)")
        }
        #expect(!store.typeInSample("q", modifiers: .command))
        #expect(!live.typeInSample("a", modifiers: []))
        #expect(visit.mac.desktop.typed == "öZ")
    }

    @Test("The three pages of a real Mac open one page about it [control:sample-visit-own-mac]")
    func pagesOfARealMacOpenOnePage() async throws {
        let (live, visit) = try await Self.open()
        let store = visit.store
        for tool in [ScreenTool.commands, .windows, .mac] {
            WorkspaceRootView(store: store).selectTool(tool)
            #expect(store.openPage == .ownMac, "\(tool)")
            #expect(!store.menus.isSheetPresented && !store.displayFocusState.isDisplayFocusSheetPresented)
            store.openPage = nil
        }
        store.openShortcutEditor()
        #expect(store.openPage == .ownMac)
        #expect(live.openPage == nil)
    }

    @Test("A start of a real Session ends the sample and frees its store [control:sample-visit-end]")
    func realSessionEndsTheSample() async throws {
        let live = makeSampleClient()
        live.openSample(renderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()))
        weak let store = live.firstScreen.sample?.store
        try await waitForClientCondition(label: "the picture") { store?.readyInputSurfaceRevision == 1 }
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.97:47800"],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        live.startAttempt(to: mac, preferredRoute: nil, token: UUID())
        #expect(live.firstScreen.sample == nil)
        #expect(live.firstScreen.hasTriedSample)
        try await waitForClientCondition(label: "the end of the store") { store == nil }
    }

    @Test("End Session in the sample goes back to the real first screen [control:sample-visit-end-session]")
    func endSessionLeavesTheSample() async throws {
        let (live, visit) = try await Self.open()
        WorkspaceRootView(store: visit.store, observesHardwareInput: false).endSession()
        try await waitForClientCondition(label: "the first screen") { live.firstScreen.sample == nil }
        #expect(live.firstScreen.hasTriedSample)
        #expect(live.connectionState == .disconnected && live.endedSession == nil)
    }

    @Test("The sample cannot start a Session, and it opens only with no Mac [control:sample-visit-no-session]")
    func sampleStartsNoSession() async throws {
        let (live, visit) = try await Self.open()
        let store = visit.store
        #expect(await !store.hasPlanToStart())
        #expect(!store.isPlanPagePresented)
        store.openSample()
        #expect(store.firstScreen.sample == nil)
        live.endSample()

        live.pairedHosts = [SessionPhone.mac("Studio Mac", key: "a")]
        live.openSample()
        #expect(live.firstScreen.sample == nil)
    }

    static func open() async throws -> (live: WorkspaceStore, visit: SampleVisit) {
        let live = makeSampleClient()
        live.openSample(renderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()))
        let visit = try #require(live.firstScreen.sample)
        try await waitForClientCondition(label: "the picture") { visit.store.readyInputSurfaceRevision == 1 }
        return (live, visit)
    }

    private static func click(at point: CGPoint, in store: WorkspaceStore) {
        press(at: point, isDown: true, in: store)
        press(at: point, isDown: false, in: store)
    }

    private static func press(at point: CGPoint, isDown: Bool, in store: WorkspaceStore) {
        store.enqueueInputEvents([.pointerButton(
            button: .left,
            isDown: isDown,
            normalizedX: Float(point.x / SampleDesktop.size.width),
            normalizedY: Float(point.y / SampleDesktop.size.height)
        )])
    }

    private static func move(to point: CGPoint, in store: WorkspaceStore) {
        store.enqueueInputEvents([.pointerMove(
            normalizedX: Float(point.x / SampleDesktop.size.width),
            normalizedY: Float(point.y / SampleDesktop.size.height)
        )])
    }
}

@MainActor
func makeSampleClient(
    lock: FaceIDLockController = FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
    dictation: FakeDictationBackend = FakeDictationBackend()
) -> WorkspaceStore {
    let keychain = InMemoryClientKeychainBackend()
    let store = WorkspaceStore(
        hostStore: PairedHostStore(backend: keychain),
        identityStore: ClientIdentityStore(backend: keychain),
        groupStore: DeviceGroupStore(backend: keychain),
        entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
        faceIDLockController: lock,
        enableBonjour: false,
        networkPathMonitor: nil,
        productivityConfig: ClientProductivityConfiguration(dictationBackend: dictation)
    )
    store.alerts = ClientAlerts(preferences: InMemoryClientPreferenceBackend())
    return store
}
