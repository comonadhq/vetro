import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The sign of a held input on the phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HoldSignTests {
    private enum Sign {
        case first, ping, last
    }

    private static let point = TouchPoint(x: 0.5, y: 0.5)
    private static let holds: [(press: InputEvent, lift: InputEvent)] = [
        (
            .key(scancode: MacKeycodeMap.keyW, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.keyW, isDown: false, modifiers: [])
        ),
        (
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
        ),
        (.device(.gameMouse(.button(.right, isDown: true))), .device(.gameMouse(.button(.right, isDown: false)))),
        (
            .device(.pencil(.hover(PencilSample(point: point, pressure: 0, altitudeAngle: 1, azimuthAngle: 0)))),
            .device(.pencil(.leave))
        ),
        (
            .device(.simulatorFingers(SimulatorFingers(first: point, second: point))),
            .device(.simulatorFingers(nil))
        )
    ]

    @Test(
        "While an input is held, the phone sends a sign each 0.5 seconds, and one at the end [control:client-hold-sign]"
    )
    func holdSendsASign() async throws {
        #expect(HoldSign().interval == .milliseconds(500))
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        let interval = Duration.milliseconds(60)
        store.productivity.deviceTouches.holdSign.interval = interval
        for hold in Self.holds {
            let before = await signs(of: phone).count
            let start = ContinuousClock.now
            await store.dispatchInputEvents([hold.press])
            try await waitForClientCondition(label: "two signs") { await signs(of: phone).count >= before + 2 }
            #expect(await signs(of: phone).dropFirst(before).prefix(2) == [.first, .ping])
            #expect(ContinuousClock.now - start >= interval)
            await store.dispatchInputEvents([hold.lift], allowWhileViewOnly: true, allowWhileUnfocused: true)
            #expect(!store.holdsInputOnTheMac)
            try await waitForClientCondition(label: "the last sign") {
                store.productivity.deviceTouches.holdSign.task == nil
            }
            #expect(await signs(of: phone).last == .last)
        }
        #expect(await isFirstInputAfterItsSign(on: phone))
        await store.dispatchInputEvents([Self.holds[2].press])
        await store.disconnect(reason: "test complete")
        #expect(store.productivity.deviceTouches.holdSign.task == nil)
        #expect(!store.holdsInputOnTheMac)
    }

    @Test("A key of the phone keyboard also goes out after the first sign [control:client-hold-phone-keyboard]")
    func phoneKeyHasASign() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        store.hardwareKeyboardChanged(isConnected: false)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true, keyboard: .phone))
        #expect(store.typeOnPhone([.delete(count: 1)]))
        await store.sendQueueTail?.value
        #expect(await isFirstInputAfterItsSign(on: phone))
        await store.disconnect(reason: "test complete")
    }

    @Test("A press during the last sign starts the signs again [control:client-hold-again]")
    func pressDuringTheLastSignSignsAgain() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        store.productivity.deviceTouches.holdSign.interval = .milliseconds(200)
        let hold = Self.holds[0]
        await store.dispatchInputEvents([hold.press])
        try await waitForClientCondition(label: "the first sign") { await signs(of: phone) == [.first] }
        await store.dispatchInputEvents([hold.lift], allowWhileViewOnly: true, allowWhileUnfocused: true)
        await phone.transport.armStallNextControlWrite()
        try await waitForClientCondition(label: "the last sign on its way") { await phone.transport.isWriteStalled }
        store.enqueueInputEvents([hold.press])
        await phone.transport.releaseStalledWrite()
        try await waitForClientCondition(label: "the next signs") {
            await signs(of: phone).suffix(3) == [.last, .first, .ping]
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("When the Mac let go, the phone ends its hold too and shows no held key [control:client-hold-let-go]")
    func phoneLetsGoWithTheMac() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        store.hold(.modifier(.shift))
        let picture = CGSize(width: 100, height: 100)
        await store.handleIndirectPointerBegan(location: CGPoint(x: 50, y: 50), in: picture, buttons: [.left])
        #expect(store.shownKeyModifiers == .shift)
        #expect(store.dispatchedHeldButtons == [.left])
        try await phone.transport.enqueueInbound(.control(.device(.letGo)))
        try await waitForClientCondition(label: "the end of the hold") { !store.holdsInputOnTheMac }
        #expect(store.shownKeyModifiers.isEmpty)
        #expect(store.productivity.deviceTouches.owners.isEmpty)

        let place = CGPoint(x: 60, y: 50)
        await store.enqueueIndirectPointerMoved(location: place, in: picture, activeButtons: [.left])?.value
        #expect(store.dispatchedHeldButtons.isEmpty)
        await store.handleIndirectPointerEnded(location: place, in: picture, remainingButtons: [])
        await store.handleIndirectPointerBegan(location: place, in: picture, buttons: [.left])
        #expect(store.dispatchedHeldButtons == [.left])
        await store.disconnect(reason: "test complete")
    }

    @Test("A new picture ends the hold on both sides, and the signs end too [control:client-hold-surface]")
    func newSurfaceEndsTheSigns() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        store.productivity.deviceTouches.holdSign.interval = .milliseconds(100)
        for hold in Self.holds {
            await store.dispatchInputEvents([hold.press])
        }
        #expect(store.holdsInputOnTheMac)
        let frames = try TestVideoEncoderHelper.makeInitialSurfaceFrames(
            display: phone.primaryDisplay,
            surfaceRevision: 2
        )
        await phone.transport.enqueueInbound(frames)
        try await waitForClientCondition(label: "the last sign") { await signs(of: phone).last == .last }
        #expect(!store.holdsInputOnTheMac)
        await store.disconnect(reason: "test complete")
    }

    @Test("A command ends a held key, and its late message ends no new hold [control:client-hold-command]")
    func commandEndsTheHoldFirst() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        await phone.transport.stopAnsweringPings()
        store.productivity.deviceTouches.holdSign.interval = .seconds(60)
        store.hold(.modifier(.shift))
        await store.sendQueueTail?.value
        #expect(store.holdsInputOnTheMac)
        let command = try MenuCommandName(app: FrontmostAppBundleID("com.example.editor"), path: ["File", "Save"])
        let run = Task { await store.runMenuCommand(command) }
        try await waitForClientCondition(label: "the command") {
            await phone.transport.sentFrames.last.map(isMenuCommand) == true
        }
        #expect(store.shownKeyModifiers.isEmpty)
        #expect(!store.holdsInputOnTheMac)
        let lift = InputEvent.key(scancode: MacKeycodeMap.shift, isDown: false, modifiers: [])
        #expect(await phone.transport.sentSurfaceInputs.last?.event == lift)

        let picture = CGSize(width: 100, height: 100)
        await store.handleIndirectPointerBegan(location: CGPoint(x: 50, y: 50), in: picture, buttons: [.left])
        try await phone.transport.enqueueInbound([.control(.device(.letGo)), .control(.ping(timestampMs: 9))])
        try await waitForClientCondition(label: "the answer to the ping of the Mac") {
            await phone.transport.sentControlMessages.last == .pong(timestampMs: 9)
        }
        #expect(store.dispatchedHeldButtons == [.left])
        run.cancel()
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A silent Mac ends the hold on the phone, and a late message ends no new one [control:client-hold-silent-mac]"
    )
    func silentMacEndsTheHold() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        await phone.transport.stopAnsweringPings()
        store.productivity.deviceTouches.holdSign.interval = .milliseconds(50)
        store.hold(.modifier(.shift))
        try await waitForClientCondition(label: "the end of the hold and of the signs") {
            await signs(of: phone).last == .last && store.productivity.deviceTouches.holdSign.task == nil
        }
        #expect(await signs(of: phone).filter { $0 == .ping }.count > HoldSign.unansweredPingLimit)
        #expect(store.shownKeyModifiers.isEmpty)
        #expect(!store.holdsInputOnTheMac)

        store.productivity.deviceTouches.holdSign.interval = .seconds(60)
        for (answer, isHeld) in [(0, true), (HoldSign.pingTime, false)] {
            store.hold(.modifier(.shift))
            try await phone.transport.enqueueInbound([
                .control(.pong(timestampMs: answer)), .control(.device(.letGo)), .control(.ping(timestampMs: answer))
            ])
            try await waitForClientCondition(label: "the answer to the ping of the Mac") {
                await phone.transport.sentControlMessages.last == .pong(timestampMs: answer)
            }
            await store.sendQueueTail?.value
            try await waitForClientCondition(label: "held: \(isHeld)") { store.holdsInputOnTheMac == isHeld }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("An older Mac gets a ping, but no first and no last sign [control:client-hold-older]")
    func olderMacGetsNoSign() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.gamepad))
        phone.store.productivity.deviceTouches.holdSign.interval = .milliseconds(20)
        await phone.store.dispatchInputEvents([Self.holds[0].press])
        try await waitForClientCondition(label: "two pings") { await signs(of: phone).count >= 2 }
        #expect(await signs(of: phone).allSatisfy { $0 == .ping })
        await phone.store.disconnect(reason: "test complete")
    }

    private func isFirstInputAfterItsSign(on phone: DisplayFocusClientFixture) async -> Bool {
        let frames = await phone.transport.sentFrames
        let sign = frames.firstIndex { frame in
            (try? ControlMessage.decode(frame.payload)) == .device(.holding(true)) && frame.channel == .control
        }
        let input = frames.firstIndex { $0.channel == .input }
        return sign.flatMap { sign in input.map { sign < $0 } } == true
    }

    private func isMenuCommand(_ frame: WireFrame) -> Bool {
        if case .runMenuCommand = try? ControlMessage.decode(frame.payload) { frame.channel == .control } else { false }
    }

    private func signs(of phone: DisplayFocusClientFixture) async -> [Sign] {
        await phone.transport.sentControlMessages.compactMap { message in
            switch message {
            case .device(.holding(true)): .first
            case .device(.holding(false)): .last
            case .ping: .ping
            default: nil
            }
        }
    }
}
