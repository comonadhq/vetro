import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension GamepadTests {
    @Test("The tilt steers only on the side, and an upright phone can turn its screen [control:client-gamepad-upright]")
    func tiltWaitsForTheSide() async throws {
        let wide = CGSize(width: 874, height: 402)
        for (orientation, mask) in [
            (UIInterfaceOrientation.landscapeLeft, UIInterfaceOrientationMask.landscapeLeft),
            (.landscapeRight, .landscapeRight),
            (.portrait, .landscape),
            (.unknown, .landscape)
        ] {
            #expect(OrientationHold.mask(for: orientation, in: wide) == mask)
            #expect(OrientationHold.mask(for: orientation, in: CGSize(width: 402, height: 874)) == nil)
        }
        let (phone, pad) = try await openPad()
        for size in [CGSize(width: 402, height: 874), wide] {
            try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
                window.addSubview(pad)
                pad.steersByTilt = true
                let isOnItsSide = size == wide
                #expect(pad.isTiltOn == isOnItsSide)
                #expect((OrientationHold.shared.held != nil) == isOnItsSide)
                pad.removeFromSuperview()
                #expect(!pad.isTiltOn)
                #expect(OrientationHold.shared.held == nil)
            }
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Another Mac app ends the move of the controls, and its own places stay [control:client-gamepad-other-app]")
    func otherAppEndsTheMove() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try store.handleIncomingFrontmostApp(app("launcher"))
        store.setGamepadMoving(true)
        pad.isMoving = true
        let finger = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([finger], with: nil)
        store.setGamepadSheet(isPresented: true)

        try store.handleIncomingFrontmostApp(app("game"))
        #expect(!store.gamepad.isMoving)
        #expect(!store.gamepad.isSheetPresented)
        #expect(store.showsGamepadControls)
        finger.location.x += 40
        for isMoving in [true, false] {
            pad.isMoving = isMoving
            pad.touchesMoved([finger], with: nil)
        }
        pad.touchesEnded([finger], with: nil)
        #expect(store.gamepad.settings == GamepadSettings())
        #expect(GamepadSettings.load(app: store.frontmostAppBundleID, from: store.productivityConfig.toolbarDefaults)
            == GamepadSettings())
        store.setGamepadMoving(true)
        try store.handleIncomingFrontmostApp(app("game"))
        #expect(store.gamepad.isMoving)
        store.controllerConnected(true)
        store.setGamepadMoving(true)
        #expect(store.showsGamepadControls)
        try store.handleIncomingFrontmostApp(app("launcher"))
        #expect(!store.showsGamepadControls)
    }

    @Test("The move of the controls ends with the form, and the next form plays [control:client-gamepad-again]")
    func moveEndsWithTheForm() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setGamepadMoving(true)
        store.selectScreenTool(.touch)
        #expect(!store.gamepad.isMoving)
        store.setGamepad(isOn: true)
        #expect(!store.gamepad.isMoving)
        let thumb = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([thumb], with: nil)
        pad.touchesEnded([thumb], with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            .key(scancode: MacKeycodeMap.space, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.space, isDown: false, modifiers: [])
        ])
        #expect(store.gamepad.settings.moves.isEmpty)
    }
}
