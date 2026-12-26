import CoreProtocol
import Foundation
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("The phone asks the Mac and keeps the order of its events", .serialized, .timeLimit(.minutes(1)))
struct ContentTouchWireTests {
    enum Sent: Equatable, Sendable {
        case event(InputEvent)
        case touch(TouchMessage)
    }

    @Test("The question goes first, and a new click goes before each press [control:content-wire-order]")
    func messagesKeepTheirOrder() async throws {
        let lab = try await WireLab.start()
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        #expect(try await lab.takeSent() == [.touch(.kindQuestion(PointQuestion(
            number: 2, surfaceRevision: lab.surface, normalizedX: 0.5, normalizedY: 0.5
        )))])
        try await lab.answer(.movable, number: 2, at: 1.01)
        lab.move(CGPoint(x: 200, y: 90), at: 1.02)
        lab.up(CGPoint(x: 200, y: 90), at: 1.03)
        #expect(await lab.takeSent() == [
            .touch(.newClick),
            .event(.pointerMove(normalizedX: 0.5, normalizedY: 0.5)),
            .event(.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)),
            .event(.pointerMove(normalizedX: 0.625, normalizedY: 0.5)),
            .event(.pointerButton(button: .left, isDown: false, normalizedX: 0.625, normalizedY: 0.5))
        ])

        lab.down(CGPoint(x: 160, y: 90), at: 3)
        try await lab.answer(.text, number: 4, at: 3.01)
        lab.store.advancePictureTouch(to: 3.5)
        #expect(lab.store.shownPictureHold == PictureHold(number: 4, point: CGPoint(x: 160, y: 90), selectsText: true))
        lab.up(CGPoint(x: 160, y: 90), at: 3.6)
        #expect(lab.store.shownPictureHold == nil)
        let events = await lab.takeSent().compactMap { if case let .event(event) = $0 { event } else { nil } }
        #expect(events.map(\.buttonStep) == [
            nil, "left down", "left up", "left down", "left up", nil, "right down", "right up"
        ])
        await lab.phone.stop()
    }

    @Test("The hold counts with a timer, and a closed gate presses nothing [control:content-closed-gate]")
    func closedGatePressesNothing() async throws {
        let lab = try await WireLab.start()
        lab.store.pictureTouch.waitUntil = { _ in }
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.phone.wait("the hold") { lab.store.shownPictureHold != nil }
        lab.cancel()
        #expect(lab.store.shownPictureHold == nil)

        lab.store.pictureTouch.waitUntil = { _ in try await Task.sleep(for: .seconds(3600)) }
        for closesWithASheet in [true, false] {
            lab.down(CGPoint(x: 160, y: 90), at: 5)
            let number = try #require(lab.store.pictureTouch.sequence?.number)
            _ = await lab.takeSent()
            if closesWithASheet {
                await lab.store.setModalPresented(true)
            } else {
                lab.setHostInput(isOn: false)
            }
            _ = await lab.takeSent()
            try await lab.answer(.text, number: number, at: 5.4)
            lab.store.advancePictureTouch(to: 5.5)
            #expect(await lab.takeSent().isEmpty)
            #expect(lab.store.pictureTouchEngine.mode == .idle)
            #expect(lab.store.shownPictureHold == nil)
            lab.cancel()
            await lab.store.setModalPresented(false)
            lab.setHostInput(isOn: true)
        }
        await lab.phone.stop()
    }

    @Test("A lost focus ends the scroll of the picture one time [control:content-scroll-end]")
    func lostFocusEndsTheScroll() async throws {
        let lab = try await WireLab.start()
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(.page, number: 2, at: 1.01)
        lab.move(CGPoint(x: 160, y: 130), at: 1.02)
        #expect(await lab.takeSent().last == .event(.scroll(
            deltaX: 0, deltaY: 30, isPrecise: true, phase: .active(.began)
        )))
        await lab.store.setModalPresented(true)
        lab.move(CGPoint(x: 160, y: 140), at: 1.03)
        lab.up(CGPoint(x: 160, y: 140), at: 1.04)
        #expect(await lab.takeSent() == [.event(.scroll(
            deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled)
        ))])
        await lab.phone.stop()
    }

    @Test("A new size of the picture lifts everything one time [control:content-size-change]")
    func newSizeLiftsEverything() async throws {
        let lab = try await WireLab.start()
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(.movable, number: 2, at: 1.01)
        lab.move(CGPoint(x: 200, y: 90), at: 1.02)
        _ = await lab.takeSent()
        lab.view.frame.size = CGSize(width: 180, height: 320)
        lab.view.layoutIfNeeded()
        lab.up(CGPoint(x: 100, y: 90), at: 1.03)
        #expect(await lab.takeSent().map(\.buttonStep) == ["left up"])
        await lab.phone.stop()
    }

    @Test("An older Mac and a Pencil get the events of today [control:content-older-mac]")
    func olderMacGetsTheEventsOfToday() async throws {
        for (hasBit, isPencil) in [(false, false), (true, true)] {
            let lab = try await WireLab.start(hasBit: hasBit, isPencil: isPencil)
            lab.down(CGPoint(x: 160, y: 90), at: 1)
            lab.move(CGPoint(x: 200, y: 90), at: 1.02)
            lab.up(CGPoint(x: 200, y: 90), at: 1.03)
            #expect(await lab.takeSent() == [
                .event(.pointerMove(normalizedX: 0.5, normalizedY: 0.5)),
                .event(.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)),
                .event(.pointerMove(normalizedX: 0.625, normalizedY: 0.5)),
                .event(.pointerButton(button: .left, isDown: false, normalizedX: 0.625, normalizedY: 0.5))
            ])
            await lab.phone.stop()
        }
    }

    @Test("A slow answer ends the wait of the next touch [control:content-wait-clock]")
    func slowAnswerEndsTheNextWait() {
        let touch = PictureTouchRuntime()
        #expect(touch.waitLimit(at: 0) == 0.05)
        for (answer, next) in [(0.05, 0.05), (0.051, 0), (0.02, 0.05)] {
            touch.noteQuestion(2, at: 0)
            touch.noteAnswer(4, at: 0.001)
            touch.noteAnswer(2, at: answer)
            #expect(touch.waitLimit(at: 11) == next)
        }
        touch.noteQuestion(6, at: 0)
        #expect(touch.waitLimit(at: 0.05) == 0.05)
        touch.noteQuestion(8, at: 30)
        #expect(touch.waitLimit(at: 30.2) == 0)
        touch.forgetSession()
        #expect(touch.waitLimit(at: 31) == 0.05)
    }

    @Test("A touch knows the coast that it stops and the scroll that it follows [control:content-touch-memory]")
    func touchKnowsTheLastScroll() {
        let touch = PictureTouchRuntime()
        #expect(!touch.stopsCoast(at: 0))
        #expect(!touch.followsScroll(at: .zero, time: 0))
        touch.noteCoast(velocityX: 60, velocityY: 80, at: 10)
        touch.noteCoast(velocityX: 60, velocityY: 79, at: 11)
        #expect(touch.stopsCoast(at: 10.2))
        #expect(!touch.stopsCoast(at: 10.21))
        touch.forgetCoast()
        #expect(!touch.stopsCoast(at: 10.1))

        touch.sequence = PictureTouchSequence(
            number: 2, point: CGPoint(x: 300, y: 100), surfaceRevision: 1, sessionToken: UUID()
        )
        touch.noteScrollEnd(at: 20)
        for (x, time, follows) in [
            (CGFloat(300), 21.0, true), (344, 20.5, true), (345, 20.5, false), (300, 21.1, false)
        ] {
            #expect(touch.followsScroll(at: CGPoint(x: x, y: 100), time: time) == follows)
        }
        touch.noteCoast(velocityX: 0, velocityY: 30, at: 20.9)
        #expect(touch.followsScroll(at: CGPoint(x: 300, y: 100), time: 21.8))
        touch.noteCoast(velocityX: 0, velocityY: 500, at: 40)
        #expect(!touch.followsScroll(at: CGPoint(x: 300, y: 100), time: 40.1))
    }

    @Test("A tap that stops a coast clicks nothing, and the next touch there scrolls [control:content-coast-wire]")
    func coastReachesTheNextTouch() async throws {
        let lab = try await WireLab.start()
        lab.store.pictureTouch.now = { 1.1 }
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(.page, number: 2, at: 1.01)
        lab.move(CGPoint(x: 160, y: 120), at: 1.02)
        lab.move(CGPoint(x: 160, y: 160), at: 1.04)
        lab.up(CGPoint(x: 160, y: 160), at: 1.05)
        lab.store.pictureTouch.now = { 1.1 }
        #expect(lab.store.stepActiveScrollMomentum(dt: 0.01) != nil)

        lab.down(CGPoint(x: 160, y: 90), at: 1.15)
        lab.up(CGPoint(x: 160, y: 90), at: 1.2)
        lab.down(CGPoint(x: 160, y: 90), at: 1.25)
        lab.up(CGPoint(x: 160, y: 90), at: 1.28)
        #expect(await lab.takeSent().compactMap(\.buttonStep) == ["left down", "left up"])

        lab.down(CGPoint(x: 160, y: 90), at: 1.9)
        try await lab.answer(.movable, number: #require(lab.store.pictureTouch.sequence?.number), at: 1.91)
        lab.move(CGPoint(x: 160, y: 120), at: 1.92)
        #expect(await lab.takeSent().last == .event(.scroll(
            deltaX: 0, deltaY: 20, isPrecise: true, phase: .active(.began)
        )))
        await lab.phone.stop()
    }

    @Test("With VoiceOver, a slide scrolls at once [control:content-voiceover]")
    func voiceOverNeverWaits() async throws {
        let lab = try await WireLab.start()
        lab.store.pictureTouch.isVoiceOverOn = { true }
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        lab.move(CGPoint(x: 160, y: 120), at: 1.001)
        #expect(await lab.takeSent().last == .event(.scroll(
            deltaX: 0, deltaY: 20, isPrecise: true, phase: .active(.began)
        )))
        await lab.phone.stop()
    }

    @Test("With VoiceOver, one sentence says what a slide and a lift do [control:content-spoken-hold]", arguments: [
        (PointKind.text, "Word selected. Slide to select more, or lift for the menu."),
        (.page, "Held. Slide to move, or lift for the menu.")
    ])
    func holdSaysWhatFollows(kind: PointKind, sentence: String) async throws {
        let lab = try await WireLab.start()
        lab.store.pictureTouch.isVoiceOverOn = { true }
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(kind, number: 2, at: 1.01)
        lab.store.advancePictureTouch(to: 1.5)
        let hold = try #require(lab.store.shownPictureHold)
        #expect(String(localized: hold.spokenSentence) == sentence)
        await lab.phone.stop()
    }

    @Test("After a password field, the first slide scrolls and shows no ring before it [control:content-after-block]")
    func slideAfterAPasswordFieldScrolls() async throws {
        let lab = try await WireLab.start()
        lab.store.handleIncomingInputBlock(.passwordField)
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        lab.store.advancePictureTouch(to: 1.5)
        #expect(lab.store.pictureTouchEngine.hold != nil)
        #expect(lab.store.shownPictureHold == nil)
        lab.cancel()
        _ = await lab.takeSent()

        lab.down(CGPoint(x: 160, y: 90), at: 3)
        lab.move(CGPoint(x: 160, y: 120), at: 3.06)
        #expect(await lab.takeSent().compactMap(\.buttonStep).isEmpty)
        #expect(lab.store.pictureTouchEngine.start.rules == .content)
        await lab.phone.stop()
    }

    @Test("A block that starts during a hold takes the ring away [control:content-block-ring]")
    func blockTakesTheRingAway() async throws {
        let lab = try await WireLab.start()
        let blocks: [@MainActor (Bool) -> Void] = [
            { lab.store.handleIncomingInputBlock($0 ? .passwordField : nil) },
            { lab.setHostInput(isOn: !$0) },
            { isOn in
                let state = HostLockStatePayload(
                    isScreenLocked: isOn, isRemoteUnlockEnabled: false, isRemoteUnlockConfigured: false
                )
                lab.store.handleIncomingHostLockState(state, token: lab.store.activeSessionToken)
            }
        ]
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        lab.store.advancePictureTouch(to: 1.5)
        for block in blocks {
            #expect(lab.store.shownPictureHold != nil)
            block(true)
            #expect(lab.store.shownPictureHold == nil)
            block(false)
        }
        lab.cancel()
        await lab.phone.stop()
    }

    @Test("A second finger presses nothing while a mouse holds the button [control:content-mouse-holds]")
    func mouseKeepsItsButton() async throws {
        let lab = try await WireLab.start()
        lab.store.enqueueIndirectPointerBegan(
            location: CGPoint(x: 20, y: 20), in: lab.view.bounds.size, buttons: [.left]
        )
        #expect(await lab.takeSent().compactMap(\.buttonStep) == ["left down"])
        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(.text, number: #require(lab.store.pictureTouch.sequence?.number), at: 1.1)
        let second = SyntheticFinger(isPencil: false)
        second.location = CGPoint(x: 200, y: 90)
        lab.view.touchesBegan([second], with: SyntheticTouchEvent(at: 1.6))
        #expect(await lab.takeSent().compactMap(\.buttonStep).isEmpty)
        lab.view.touchesCancelled([lab.finger, second], with: nil)
        await lab.phone.stop()
    }

    @Test("The practice names the gestures of the connected Mac [control:content-practice-text]")
    func practiceFitsTheMac() async throws {
        for (hasBit, scroll, drag) in [
            (
                true,
                "Slide one finger up or down on the Mac picture to scroll.",
                "Hold the Mac picture until a ring shows, then slide to drag."
            ),
            (false, "Slide two fingers up or down to scroll.", "Slide one finger on the Mac picture to drag.")
        ] {
            let lab = try await WireLab.start(hasBit: hasBit)
            let rules = lab.store.pictureTouchRules
            #expect(rules == (hasBit ? .content : .classic))
            for (step, text) in [(PracticeStep.scroll, scroll), (.drag, drag)] {
                #expect(String(localized: step.sentence(for: .touch, needsKeyboard: false, rules: rules)) == text)
            }
            await lab.phone.stop()
        }
    }

    @Test("The numbers rise by 2 [control:content-touch-number]")
    func numbersRiseByTwo() {
        let touch = PictureTouchRuntime()
        #expect((touch.nextNumber(), touch.nextNumber()) == (2, 4))
    }
}

extension ContentTouchWireTests {
    @Test(
        "A tap on the frame of a step clicks and ends it, and a scroll or a menu keeps it [control:ask-finger-touch]",
        arguments: [PointKind.unknown, .page, .text, .handle, .movable]
    )
    func stepForTheFingerTakesItsTap(kind: PointKind) async throws {
        let lab = try await WireLab.start()
        lab.store.ask.id = UUID()
        lab.store.ask.state = try .ended(.forYourFinger(.sample("Send"), isFoundByAI: false))
        lab.store.ask.pictureRevision = lab.surface
        #expect(lab.store.isFingerStepShown)

        lab.down(CGPoint(x: 160, y: 90), at: 1)
        try await lab.answer(.page, number: 2, at: 1.01)
        lab.move(CGPoint(x: 160, y: 130), at: 1.02)
        lab.up(CGPoint(x: 160, y: 130), at: 1.2)
        #expect(await lab.takeSent().compactMap(\.buttonStep).isEmpty)
        #expect(lab.store.isFingerStepShown)

        lab.down(CGPoint(x: 160, y: 90), at: 5)
        lab.store.advancePictureTouch(to: 5.5)
        lab.up(CGPoint(x: 160, y: 90), at: 5.6)
        #expect(await lab.takeSent().compactMap(\.buttonStep) == ["right down", "right up"])
        #expect(lab.store.isFingerStepShown)

        lab.down(CGPoint(x: 160, y: 90), at: 9)
        try await lab.answer(kind, number: #require(lab.store.pictureTouch.sequence?.number), at: 9.01)
        lab.up(CGPoint(x: 160, y: 90), at: 9.1)
        #expect(await lab.takeSent().compactMap(\.buttonStep) == ["left down", "left up"])
        #expect(lab.store.visibleAsk == nil)
        await lab.phone.stop()
    }
}

@MainActor
private struct WireLab {
    let phone: SessionPhone
    let view: IndirectPointerCaptureUIView
    let finger: SyntheticFinger
    let surface: UInt64
    private let taken = AtomicBox(0)
    private static let display = DisplayDescriptor(
        id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2
    )

    var store: WorkspaceStore {
        phone.store
    }

    static func start(hasBit: Bool = true, isPencil: Bool = false) async throws -> Self {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let all = ProtocolFeatureSet.v1Baseline.union(.touchContent)
        store.localProtocolFeatures = all
        try phone.shelf.answerNext(with: TestVideoEncoderHelper.makeWelcomeAndInitialSurfaceFrames(
            hostName: "Mac", display: display, features: hasBit ? all : all.subtracting(.touchContent)
        ))
        try await store.connect(to: phone.studio)
        try await phone.wait("the surface") { store.readyInputSurfaceRevision != nil }
        store.pictureTouch.waitUntil = { _ in try await Task.sleep(for: .seconds(3600)) }
        store.pictureTouch.isVoiceOverOn = { false }
        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        view.layoutIfNeeded()
        let lab = try Self(
            phone: phone,
            view: view,
            finger: SyntheticFinger(isPencil: isPencil),
            surface: #require(store.readyInputSurfaceRevision)
        )
        _ = await lab.takeSent()
        return lab
    }

    func down(_ point: CGPoint, at time: TimeInterval) {
        finger.location = point
        view.touchesBegan([finger], with: SyntheticTouchEvent(at: time))
    }

    func move(_ point: CGPoint, at time: TimeInterval) {
        finger.location = point
        view.touchesMoved([finger], with: SyntheticTouchEvent(at: time))
    }

    func up(_ point: CGPoint, at time: TimeInterval) {
        finger.location = point
        view.touchesEnded([finger], with: SyntheticTouchEvent(at: time))
    }

    func setHostInput(isOn: Bool) {
        store.connectionState = .connected(hostName: "Mac", displays: [Self.display], hostInputEnabled: isOn)
    }

    func cancel() {
        view.touchesCancelled([finger], with: nil)
    }

    func answer(_ kind: PointKind, number: UInt32, at time: TimeInterval) async throws {
        store.pictureTouch.now = { time }
        store.applyKindAnswer(kind, number: number)
    }

    func takeSent() async -> [ContentTouchWireTests.Sent] {
        await store.sendQueueTail?.value
        let frames = await phone.shelf.last?.sentFrames ?? []
        let all: [ContentTouchWireTests.Sent] = frames.compactMap { frame in
            if frame.channel == .input {
                return (try? SurfaceInput.decode(frame.payload)).map { .event($0.event) }
            }
            guard case let .touch(message) = try? ControlMessage.decode(frame.payload) else {
                return nil
            }
            return .touch(message)
        }
        let new = all.dropFirst(taken.get())
        taken.set(all.count)
        return Array(new)
    }
}

private final class SyntheticFinger: UITouch {
    var location = CGPoint.zero
    private let isPencil: Bool

    init(isPencil: Bool) {
        self.isPencil = isPencil
        super.init()
    }

    override var type: UITouch.TouchType {
        isPencil ? .pencil : .direct
    }

    override func location(in _: UIView?) -> CGPoint {
        location
    }
}

private extension InputEvent {
    var buttonStep: String? {
        if case let .pointerButton(button, isDown, _, _) = self {
            "\(button) \(isDown ? "down" : "up")"
        } else {
            nil
        }
    }
}

private extension ContentTouchWireTests.Sent {
    var buttonStep: String? {
        if case let .event(event) = self { event.buttonStep } else { nil }
    }
}
