import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension GamepadTests {
    @Test("A direct controller releases during a picture fault and ignores a repeat report of the front app")
    func directGamepadPicture() async throws {
        let (phone, _) = try await openPad(features: .v1Baseline.union(.directGamepad))
        let store = phone.store
        defer { Task { await store.disconnect(reason: "finished") } }
        let game = try app("game")
        store.handleIncomingFrontmostApp(game)
        store.setDirectGamepad(true)
        let held = GamepadState(buttons: .b)
        store.useGamepad { $0.controller = held }
        await store.sendQueueTail?.value
        store.handleIncomingFrontmostApp(game)
        await store.sendQueueTail?.value
        #expect(store.holdsInputOnTheMac)
        #expect(InputEvent.device(.gamepad(.neutral)).isRelease)
        store.videoRenderer.handleDisplayLayerFailure()
        store.useGamepad { $0.controller = .neutral }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [.device(.gamepad(held)), .device(.gamepad(.neutral))])
        #expect(!store.holdsInputOnTheMac)
        try store.handleIncomingFrontmostApp(app("another"))
        #expect(!store.usesDirectGamepad)
        store.handleIncomingFrontmostApp(game)
        #expect(store.usesDirectGamepad)
    }

    @Test("Direct gamepad sends each state once, with no key or mouse events")
    func directGamepad() async throws {
        let (phone, _) = try await openPad(features: .v1Baseline.union(.directGamepad))
        let store = phone.store
        defer { Task { await store.disconnect(reason: "finished") } }
        #expect(store.canUseDirectGamepad && !store.usesDirectGamepad)
        store.setDirectGamepad(true)
        let held = GamepadState(
            leftStick: .init(x: 53, y: -57),
            rightStick: .init(x: 24400, y: 1000),
            leftTrigger: 16,
            rightTrigger: 211,
            buttons: [.a, .menu]
        )
        for _ in 0 ..< 2 { store.useGamepad { $0.controller = held } }
        await store.sendQueueTail?.value
        #expect(store.holdsInputOnTheMac)
        #expect(await inputs(of: phone) == [.device(.gamepad(held))])
        #expect(store.productivity.deviceTouches.gamepad.turning == nil)
        store.setDirectGamepad(false)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [.device(.gamepad(held)), .device(.gamepad(.neutral))])
        #expect(!store.holdsInputOnTheMac)
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = GamepadState(buttons: .a) }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).last == .key(scancode: MacKeycodeMap.space, isDown: true, modifiers: []))
    }

    @Test("An older Mac stays on the keyboard and mouse path")
    func olderGamepad() async throws {
        let (phone, _) = try await openPad()
        defer { Task { await phone.store.disconnect(reason: "finished") } }
        phone.store.setDirectGamepad(true)
        #expect(!phone.store.canUseDirectGamepad && !phone.store.usesDirectGamepad)
    }

    @Test("After a block each held axis, trigger and button must return to rest")
    func directGamepadBlock() async throws {
        let (phone, _) = try await openPad(features: .v1Baseline.union(.directGamepad))
        let store = phone.store
        defer { Task { await store.disconnect(reason: "finished") } }
        store.setDirectGamepad(true)
        let held = GamepadState(
            leftStick: .init(x: 20000, y: 0),
            rightStick: .init(x: 0, y: -28000),
            leftTrigger: 8,
            buttons: .x
        )
        store.useGamepad { $0.controller = held }
        await store.sendQueueTail?.value
        await store.setModalPresented(true)
        store.useGamepad { $0.controller = held }
        await store.setModalPresented(false)
        store.useGamepad { $0.controller = held }
        store.useGamepad { $0.controller.buttons.insert(.b) }
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = held }
        await store.sendQueueTail?.value
        let expected = [held, .neutral, GamepadState(buttons: .b), .neutral, held]
        #expect(await inputs(of: phone) == expected.map { .device(.gamepad($0)) })
        store.endGamepad()
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).last == .device(.gamepad(.neutral)))
        #expect(!store.holdsInputOnTheMac)
    }
}
