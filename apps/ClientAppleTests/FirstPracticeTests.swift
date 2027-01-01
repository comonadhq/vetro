import CoreProtocol
import CryptoNoise
import Foundation
import Observation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

private func press(at x: Float, isDown: Bool) -> InputEvent {
    .pointerButton(button: .left, isDown: isDown, normalizedX: x, normalizedY: 0.5)
}

private func move(to x: Float) -> InputEvent {
    .pointerMove(normalizedX: x, normalizedY: 0.5)
}

private func scroll(_ points: Float) -> InputEvent {
    .scroll(deltaX: 0, deltaY: points, isPrecise: true)
}

private func key(_ scancode: UInt16, isDown: Bool = true) -> InputEvent {
    .key(scancode: scancode, isDown: isDown, modifiers: [])
}

struct StrokeCase: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let events: [InputEvent]
    let steps: [PracticeStep]
}

private let strokes = [
    StrokeCase(testDescription: "a tremble", events: [0.5, 0.51, 0.49, 0.51, 0.49].map(move), steps: []),
    StrokeCase(testDescription: "a slide", events: [0.5, 0.6, 0.66].map(move), steps: [.move]),
    StrokeCase(
        testDescription: "a click",
        events: [press(at: 0.5, isDown: true), press(at: 0.5, isDown: false)],
        steps: [.click]
    ),
    StrokeCase(
        testDescription: "a drag that returns to its start",
        events: [press(at: 0.5, isDown: true), move(to: 0.7), move(to: 0.5), press(at: 0.5, isDown: false)],
        steps: []
    ),
    StrokeCase(
        testDescription: "a press that slips",
        events: [press(at: 0.5, isDown: true), press(at: 0.502, isDown: false)],
        steps: [.click]
    ),
    StrokeCase(
        testDescription: "the shortest drag of a finger",
        events: [press(at: 0.5, isDown: true), press(at: 0.51, isDown: false)],
        steps: []
    ),
    StrokeCase(testDescription: "a short and a long scroll", events: [scroll(-20), scroll(-25)], steps: [.scroll]),
    StrokeCase(testDescription: "a held Shift", events: [key(MacKeycodeMap.shift)], steps: []),
    StrokeCase(testDescription: "an arrow key", events: [key(MacKeycodeMap.leftArrow)], steps: []),
    StrokeCase(testDescription: "Return", events: [key(MacKeycodeMap.returnKey)], steps: []),
    StrokeCase(
        testDescription: "a shortcut",
        events: [.key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: .command)],
        steps: []
    ),
    StrokeCase(testDescription: "the end of a key", events: [key(MacKeycodeMap.keyA, isDown: false)], steps: []),
    StrokeCase(testDescription: "a letter", events: [key(MacKeycodeMap.keyA)], steps: [.type]),
    StrokeCase(testDescription: "dictated text", events: [.dictatedText("hello")], steps: [.type]),
    StrokeCase(testDescription: "a correction", events: [.typedText("he", deleting: 2)], steps: [.type]),
    StrokeCase(testDescription: "a Delete of a word", events: [.typedText("", deleting: 5)], steps: [])
]

struct KeyboardCase: Sendable {
    let isShown: Bool
    let hasMouse: Bool
    let hasKeyboard: Bool
    let needsKeyboard: Bool
}

@MainActor
@Suite("Practice and tool hints", .serialized)
struct FirstPracticeTests {
    @Test("Each stroke ends only its own step [control:practice-steps]", arguments: strokes)
    func strokeEndsItsOwnStep(stroke: StrokeCase) {
        var reader = PracticeReader()
        #expect(stroke.events.compactMap { reader.read($0) } == stroke.steps)
    }

    @Test("Steps count in any order, and Touch has no move [control:practice-any-order]")
    func stepsCountInAnyOrder() {
        let scrolledFirst = FirstPractice().finishing(.scroll)
        #expect(scrolledFirst.card(for: .pointer) == .step(.move, number: 1, count: 5))
        let moved = scrolledFirst.finishing(.move).finishing(.click)
        #expect(moved.card(for: .pointer) == .step(.bigger, number: 3, count: 5))
        #expect(FirstPractice().card(for: .touch) == .step(.click, number: 1, count: 4))
        #expect(moved.finishing(.type).finishing(.bigger).card(for: .touch) == .finished)
    }

    @Test("The first Session practices until its end, and later Sessions do not [control:practice-ends-once]")
    func practiceEndsOnce() async throws {
        let defaults = try Defaults()
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        #expect(store.visibleGuideCard == .practice(.step(.move, number: 1, count: 5)))
        for event in strokes.flatMap(\.events) {
            await store.enqueueInputEvents([event])?.value
        }
        #expect(store.visibleGuideCard == .practice(.step(.bigger, number: 3, count: 5)))
        store.setZoomScale(2, centeredAt: nil)
        #expect(store.visibleGuideCard == .practice(.finished))
        await store.disconnect(reason: "done")

        let second = try await Self.connect(defaults.values)
        #expect(second.visibleGuideCard == nil)
        #expect(!second.touchAndToolbar.shownHints.isEmpty)
        await second.disconnect(reason: "done")
    }

    @Test("Skip ends the practice for later Sessions too [control:practice-skip]")
    func skipEndsThePractice() async throws {
        let defaults = try Defaults()
        let store = try await Self.connect(defaults.values)
        #expect(store.visibleGuideCard != nil)
        store.closeGuideCard()
        #expect(store.visibleGuideCard == nil)
        await store.disconnect(reason: "done")
        let second = try await Self.connect(defaults.values)
        #expect(second.visibleGuideCard == nil)
        await second.disconnect(reason: "done")
    }

    @Test("A block or App Lock hides the practice and keeps its step [control:practice-hidden-when-blocked]")
    func blockHidesThePractice() async throws {
        let defaults = try Defaults()
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        await store.enqueueInputEvents([0.2, 0.6].map(move))?.value
        let card = GuideCard.practice(.step(.click, number: 2, count: 5))
        #expect(store.visibleGuideCard == card)
        store.handleIncomingInputBlock(.passwordField)
        #expect(store.visibleGuideCard == nil)
        for event in [press(at: 0.6, isDown: true), press(at: 0.6, isDown: false), key(MacKeycodeMap.keyA)] {
            await store.enqueueInputEvents([event])?.value
        }
        store.handleIncomingInputBlock(nil)
        #expect(store.visibleGuideCard == card)

        store.faceIDLockController.enableLock()
        await store.handleScenePhaseChange(.background)
        #expect(store.visibleGuideCard == nil)
        #expect(!store.touchAndToolbar.hasEndedPractice)
        await store.disconnect(reason: "done")
    }

    @Test("Each way of input ends its step [control:practice-each-input]")
    func eachWayOfInputEndsItsStep() async throws {
        let picture = CGSize(width: 400, height: 300)
        let (start, end) = (CGPoint(x: 100, y: 100), CGPoint(x: 260, y: 100))
        let store = try await Self.connect(Defaults().values)
        store.enqueueIndirectPointerBegan(location: start, in: picture, buttons: [.left])
        await store.enqueueIndirectPointerEnded(location: start, in: picture, remainingButtons: [])?.value
        #expect(store.touchAndToolbar.practice?.done == [.click])

        store.enqueueIndirectPointerBegan(location: start, in: picture, buttons: [.left])
        store.enqueueIndirectPointerMoved(location: end, in: picture, activeButtons: [.left])
        await store.enqueueIndirectPointerEnded(location: end, in: picture, remainingButtons: [])?.value
        #expect(store.touchAndToolbar.practice?.done == [.click])

        await store.dispatchDictatedInput(.dictatedText("hello"), dictationEpoch: store.productivity.dictationEpoch)
        #expect(store.touchAndToolbar.practice?.done == [.click, .type])
        await store.disconnect(reason: "done")

        let withFingers = try await Self.connect(Defaults().values)
        withFingers.setMouseButtonFromKey(isDown: true)
        withFingers.setMouseButtonFromKey(isDown: false)
        await withFingers.sendQueueTail?.value
        #expect(withFingers.touchAndToolbar.practice?.done == [.click])
        await withFingers.enqueueInputEvents([move(to: 0.2), move(to: 0.6)])?.value
        #expect(withFingers.touchAndToolbar.practice?.done == [.click, .move])
        withFingers.enqueueInputEvents([press(at: 0.2, isDown: true), move(to: 0.5)])
        withFingers.enqueueButtonReleases([press(at: 0.5, isDown: false)], preferredSurfaceRevision: nil)
        await withFingers.sendQueueTail?.value
        #expect(withFingers.touchAndToolbar.practice?.done == [.click, .move])

        let unsent = withFingers.enqueueInputEvents([key(MacKeycodeMap.keyA)])
        await withFingers.setModalPresented(true)
        await unsent?.value
        #expect(withFingers.touchAndToolbar.practice?.done == [.click, .move])
        await withFingers.disconnect(reason: "done")
    }

    @Test("The type step names the V button only when no keyboard is there [control:practice-keyboard]", arguments: [
        KeyboardCase(isShown: true, hasMouse: false, hasKeyboard: false, needsKeyboard: false),
        KeyboardCase(isShown: false, hasMouse: false, hasKeyboard: false, needsKeyboard: true),
        KeyboardCase(isShown: false, hasMouse: true, hasKeyboard: false, needsKeyboard: true),
        KeyboardCase(isShown: false, hasMouse: true, hasKeyboard: true, needsKeyboard: false)
    ])
    func typeStepNamesTheKeyboard(row: KeyboardCase) {
        let store = FirstRunPairingTests.makeStore(transport: CodeWatchingTransport())
        store.hardwareInputChanged(isConnected: row.hasMouse)
        store.hardwareKeyboardChanged(isConnected: row.hasKeyboard)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: row.isShown))
        #expect(store.needsKeyboardForPractice == row.needsKeyboard)
        let sentence = PracticeStep.type.sentence(for: .pointer, needsKeyboard: row.needsKeyboard, rules: .content)
        #expect(sentence.key.contains("V button") == row.needsKeyboard)
    }

    @Test("The last card stays the last one, and a tool of the practice shows no hint [control:practice-last-card]")
    func lastCardStaysTheLastOne() async throws {
        let store = try await Self.connect(Defaults().values)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.selectScreenTool(.keyboard)
        store.noteUse(of: .tool(.keyboard))
        store.selectScreenTool(.pointer)
        for stroke in strokes where stroke.steps != [.move] {
            await store.enqueueInputEvents(stroke.events)?.value
        }
        store.setZoomScale(2, centeredAt: nil)
        #expect(store.visibleGuideCard == .practice(.step(.move, number: 1, count: 5)))
        store.selectScreenTool(.touch)
        #expect(store.visibleGuideCard == .practice(.finished))
        store.selectScreenTool(.pointer)
        store.noteUse(of: .tool(.pointer))
        #expect(store.visibleGuideCard == .practice(.finished))
        store.closeGuideCard()
        #expect(store.visibleGuideCard == .hint(.tool(.pointer)))
        store.closeGuideCard()
        #expect(store.visibleGuideCard == nil)

        store.selectScreenTool(.split)
        store.noteUse(of: .tool(.split))
        #expect(store.visibleGuideCard == .hint(.tool(.split)))
        store.hardwareInputChanged(isConnected: true)
        #expect(store.visibleGuideCard == nil)
        await store.disconnect(reason: "done")
    }

    @Test("The practice changes no input and redraws only at a new step [control:practice-never-blocks-input]")
    func practiceChangesNoInput() async throws {
        let events = (0 ..< 100).map { move(to: 0.5 + Float($0 % 2) / 100) } + [press(at: 0.5, isDown: true)]
        var sent: [[InputEvent]] = []
        for isSkipped in [false, true] {
            let transport = GatedOrderTransport(pauseFirstInput: false)
            let store = try await Self.connect(Defaults().values, transport: transport)
            if isSkipped {
                store.closeGuideCard()
            }
            let didRedraw = Flag()
            withObservationTracking { _ = store.visibleGuideCard } onChange: { didRedraw.raise() }
            for event in events {
                await store.enqueueInputEvents([event])?.value
            }
            #expect(!didRedraw.isRaised)
            await sent.append(transport.sentInputEvents)
            await store.disconnect(reason: "done")
        }
        #expect(sent[0] == events)
        #expect(sent[1] == events)
    }

    @Test(
        "A touch on the text of the card reaches the trackpad, and Skip is free [control:practice-touch-passes]",
        arguments: [CGSize(width: 402, height: 874), CGSize(width: 1194, height: 834)]
    )
    func touchOnTheCardReachesTheTrackpad(screen: CGSize) async throws {
        let store = try await Self.connect(Defaults().values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: screen)) { window in
            var frames = WorkspaceMeasuredFrames()
            let root = WorkspaceRootView(
                store: store,
                isPadOverride: screen.width > 1000,
                observesHardwareInput: false,
                onMeasuredFramesChange: { frames = $0 }
            )
            window.rootViewController = UIHostingController(rootView: root)
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the card on the trackpad") {
                frames.trackpadFrame.height > 0 && frames.statusBannerFrame.height > 20
            }
            window.layoutIfNeeded()
            let card = frames.statusBannerFrame.offsetBy(dx: 0, dy: window.safeAreaInsets.top)
            #expect(frames.trackpadFrame.insetBy(dx: -1, dy: -1).contains(frames.statusBannerFrame))
            let below = window.hitTest(CGPoint(x: card.minX + 140, y: card.maxY + 16), with: nil)
            #expect(below is TrackpadControlUIView)
            try await waitForClientCondition(label: "a touch on the text that reaches the trackpad") {
                window.hitTest(CGPoint(x: card.minX + 140, y: card.midY + 3), with: nil) === below
            }
            #expect(window.hitTest(CGPoint(x: card.maxX - 44, y: card.midY + 3), with: nil) !== below)
            #expect(store.visibleGuideCard != nil)
        }
        await store.disconnect(reason: "done")
    }

    static func connect(
        _ defaults: UserDefaults,
        transport: GatedOrderTransport = GatedOrderTransport(pauseFirstInput: false),
        pairing: GatedOrderTransport? = nil
    ) async throws -> WorkspaceStore {
        let isSessionOpen = Flag()
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: OpenAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            enableBonjour: false,
            transportFactory: { _ in isSessionOpen.isRaised ? pairing ?? transport : transport },
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(gestureGuideDefaults: defaults)
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host)
        try await waitForClientCondition(label: "the Session") { store.connectionState.isConnected }
        try await waitForClientCondition(label: "the picture") { store.readyInputSurfaceRevision != nil }
        isSessionOpen.raise()
        return store
    }
}

extension FirstPracticeTests {
    @Test("Each tool shows its hint one time, also after a new start [control:tool-hint-once]")
    func toolShowsItsHintOnce() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        store.selectScreenTool(.touch)
        store.noteUse(of: .tool(.touch))
        #expect(store.visibleGuideCard == .hint(.tool(.touch)))
        store.hintDidShow(.tool(.touch))
        store.closeGuideCard()
        store.noteUse(of: .tool(.touch))
        #expect(store.visibleGuideCard == nil)
        store.noteUse(of: .tool(.mac))
        #expect(store.visibleGuideCard == nil)
        #expect(store.sheetHint(for: .mac)?.key == ScreenTool.mac.hint.key)
        await store.disconnect(reason: "done")

        let second = try await Self.connect(defaults.values)
        second.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        second.noteUse(of: .tool(.touch))
        #expect(second.visibleGuideCard == nil)
        second.noteUse(of: .tool(.mac))
        #expect(second.sheetHint(for: .mac) != nil)
        await second.disconnect(reason: "done")
    }

    @Test("A hint waits for the practice and for a block, and a turned-off tool has none [control:tool-hint-waits]")
    func hintWaits() async throws {
        let defaults = try Defaults()
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        store.selectScreenTool(.touch)
        store.noteUse(of: .tool(.touch))
        store.selectScreenTool(.pointer)
        store.noteUse(of: .tool(.pointer))
        store.closeGuideCard()
        #expect(store.visibleGuideCard == nil)

        store.handleIncomingInputBlock(.passwordField)
        store.selectScreenTool(.touch)
        store.noteUse(of: .tool(.touch))
        #expect(store.visibleGuideCard == nil)
        store.handleIncomingInputBlock(nil)
        #expect(store.visibleGuideCard == .hint(.tool(.touch)))
        #expect(!store.touchAndToolbar.shownHints.contains(.tool(.touch)))
        store.selectScreenTool(.pointer)
        store.noteUse(of: .tool(.pointer))
        #expect(store.visibleGuideCard == nil)
        store.selectScreenTool(.keyboard)
        store.noteUse(of: .tool(.keyboard))
        #expect(store.visibleGuideCard == nil)
        await store.disconnect(reason: "done")
    }

    @Test("The last card and a hint close by themselves, and a lock ends a hint [control:practice-card-time]")
    func lastCardAndHintCloseByThemselves() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        store.guide.visibleTime = .milliseconds(80)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = WorkspaceRootView(store: store, observesHardwareInput: false)
            window.rootViewController = UIHostingController(rootView: root)
            window.makeKeyAndVisible()
            store.selectScreenTool(.touch)
            store.noteUse(of: .tool(.touch))
            #expect(store.visibleGuideCard == .hint(.tool(.touch)))
            try await waitForClientCondition(label: "no hint") { store.visibleGuideCard == nil }
            #expect(store.touchAndToolbar.shownHints.contains(.tool(.touch)))

            store.guide.visibleTime = .seconds(60)
            store.selectScreenTool(.split)
            store.noteUse(of: .tool(.split))
            try await waitForClientCondition(label: "the hint") {
                store.touchAndToolbar.shownHints.contains(.tool(.split))
            }
            store.handleIncomingInputBlock(.screenLocked)
            try await waitForClientCondition(label: "the end of the hint") {
                store.touchAndToolbar.waitingHint == nil
            }
            store.handleIncomingInputBlock(nil)
            #expect(store.visibleGuideCard == nil)

            store.selectScreenTool(.split)
            store.guide.visibleTime = .milliseconds(80)
            store.productivity.menus.notice = "TextEdit did not run the command."
            store.selectScreenTool(.pointer)
            store.noteUse(of: .tool(.pointer))
            try await Task.sleep(for: .milliseconds(300))
            #expect(store.visibleGuideCard == .hint(.tool(.pointer)))
            #expect(!store.touchAndToolbar.shownHints.contains(.tool(.pointer)))
        }
        await store.disconnect(reason: "done")
    }

    @Test("A hint of a sheet survives the end of a card [control:tool-hint-sheet]")
    func sheetHintSurvivesTheEndOfACard() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.noteUse(of: .tool(.touch))
        #expect(store.guideCardDidShow(.hint(.tool(.touch))))
        store.noteUse(of: .tool(.windows))
        store.guideCardDidHide(.hint(.tool(.touch)))
        #expect(store.sheetHint(for: .windows) != nil)
        await store.disconnect(reason: "done")
    }

    @Test("The largest text shows in full and stays in the trackpad [control:practice-card-size]", arguments: [
        GuideCard.practice(.step(.bigger, number: 3, count: 5)), .practice(.step(.type, number: 3, count: 4)),
        .practice(.finished), .hint(.tool(.split))
    ])
    func largestTextStaysInTheTrackpad(card: GuideCard) async throws {
        let view = VStack(spacing: 0) {
            GuideCardView(card: card, model: .pointer, needsKeyboard: true, rules: .content, onClose: {})
                .frame(width: 390, height: 190, alignment: .top)
                .clipped()
            Spacer(minLength: 0)
        }
        .environment(\.dynamicTypeSize, .accessibility5)
        let sentence = String(localized: card.shownSentence(for: .pointer, needsKeyboard: true, rules: .content))
        let text = try await recognizeRenderedLines(in: view).map(\.text).joined(separator: " ")
        let missing = sentence.split(separator: " ").filter { !text.localizedCaseInsensitiveContains($0) }
        #expect(missing.isEmpty, "\(text)")
    }
}

private final class Flag: Sendable {
    private let value = Mutex(false)

    var isRaised: Bool {
        value.withLock { $0 }
    }

    func raise() {
        value.withLock { $0 = true }
    }
}

final class Defaults {
    let values: UserDefaults
    private let name = "vetro.test.practice.\(UUID().uuidString)"

    init(hasEndedPractice: Bool = false) throws {
        values = try #require(UserDefaults(suiteName: name))
        values.set(hasEndedPractice, forKey: TouchGestureGuidePreference.dismissedStorageKey)
    }

    deinit {
        values.removePersistentDomain(forName: name)
    }
}
