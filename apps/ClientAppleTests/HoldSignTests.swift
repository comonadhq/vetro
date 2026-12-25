import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The sign of a held input on the phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HoldSignTests {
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
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        for hold in Self.holds {
            let before = await signs(of: phone).count
            let start = ContinuousClock.now
            await store.dispatchInputEvents([hold.press])
            try await waitForClientCondition(label: "three signs") {
                await signs(of: phone).dropFirst(before) == [true, true, true]
            }
            #expect(ContinuousClock.now - start >= HoldSign.interval * 2)
            await store.dispatchInputEvents([hold.lift], allowWhileViewOnly: true, allowWhileUnfocused: true)
            #expect(!store.holdsInputOnTheMac)
            try await waitForClientCondition(label: "the last sign") {
                store.productivity.deviceTouches.holdSign.task == nil
            }
            #expect(await signs(of: phone).last == false)
        }
        #expect(await isFirstInputAfterItsSign(on: phone))
        await store.dispatchInputEvents([Self.holds[2].press])
        await store.disconnect(reason: "test complete")
        #expect(store.productivity.deviceTouches.holdSign.task == nil)
        #expect(!store.holdsInputOnTheMac)
    }

    @Test("A press during the last sign starts the signs again [control:client-hold-again]")
    func pressDuringTheLastSignSignsAgain() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        let hold = Self.holds[0]
        await store.dispatchInputEvents([hold.press])
        try await waitForClientCondition(label: "the first sign") { await signs(of: phone) == [true] }
        await store.dispatchInputEvents([hold.lift], allowWhileViewOnly: true, allowWhileUnfocused: true)
        await phone.transport.armStallNextControlWrite()
        try await waitForClientCondition(label: "the last sign on its way") { await phone.transport.isWriteStalled }
        store.enqueueInputEvents([hold.press])
        await phone.transport.finishStalledWrite()
        try await waitForClientCondition(label: "the next signs") {
            await signs(of: phone).suffix(3) == [false, true, true]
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
        await store.disconnect(reason: "test complete")
    }

    @Test("A new picture ends the hold on both sides, and the signs end too [control:client-hold-surface]")
    func newSurfaceEndsTheSigns() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline)
        let store = phone.store
        for hold in Self.holds {
            await store.dispatchInputEvents([hold.press])
        }
        #expect(store.holdsInputOnTheMac)
        let frames = try TestVideoEncoderHelper.makeInitialSurfaceFrames(
            display: phone.primaryDisplay,
            surfaceRevision: 2
        )
        await phone.transport.enqueueInbound(frames)
        try await waitForClientCondition(label: "the last sign") { await signs(of: phone).last == false }
        #expect(!store.holdsInputOnTheMac)
        await store.disconnect(reason: "test complete")
    }

    @Test("An older Mac gets no sign [control:client-hold-older]")
    func olderMacGetsNoSign() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.gamepad))
        await phone.store.dispatchInputEvents([Self.holds[0].press])
        #expect(phone.store.holdsInputOnTheMac)
        #expect(phone.store.productivity.deviceTouches.holdSign.task == nil)
        #expect(await signs(of: phone).isEmpty)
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

    private func signs(of phone: DisplayFocusClientFixture) async -> [Bool] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .device(.holding(isHolding)) = message { isHolding } else { nil }
        }
    }
}
