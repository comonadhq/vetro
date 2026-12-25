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
}
