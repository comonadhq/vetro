import SwiftUI
import Testing
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

@Suite("Shared parts of both apps")
struct KitPartsTests {
    @Test("Nothing moves with Reduce Motion [control:kit-motion-scale]")
    func motionScale() {
        for motion in KitMotion.allCases {
            #expect(motion.animation(in: VetroOpticalPolicy()) != nil)
            #expect(motion.animation(in: VetroOpticalPolicy(reduceMotion: true)) == nil)
        }
        #expect(KitMotion.settle.animation(in: VetroOpticalPolicy(lowPower: true)) == nil)
        #expect(KitMotion.quick.animation(in: VetroOpticalPolicy(lowPower: true)) != nil)
    }
}
