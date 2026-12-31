import SwiftUI
import Testing
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

@Suite("Shared parts of both apps")
struct KitPartsTests {
    @Test("A step has a number of two digits and says its place and its end [control:kit-step-place]")
    func stepPlace() {
        #expect(KitStepPlace(number: 1, count: 3).index == "01")
        #expect(KitStepPlace(number: 10, count: 12).index == "10")

        let place = KitStepPlace(number: 2, count: 3)
        #expect(place.short == "02 / 03")
        #expect(String(localized: place.spoken(.now)) == "Step 2 of 3")
        #expect(String(localized: place.spoken(.next)) == "Step 2 of 3")
        #expect(String(localized: place.spoken(.done)) == "Step 2 of 3, done")
    }

    @Test("The edge has the three colors of the brand, and it is plain without glass [control:kit-prism-edge]")
    func prismEdge() {
        #expect(VetroPrism.stops == [
            VetroPrism.Stop(hex: 0x2F6FE4, place: 0),
            VetroPrism.Stop(hex: 0xBFE4FF, place: 0.52),
            VetroPrism.Stop(hex: 0xFFA95E, place: 1)
        ])
        #expect(VetroPrism(in: VetroOpticalPolicy()) == .light)
        #expect(VetroPrism(in: VetroOpticalPolicy(reduceMotion: true)) == .light)
        for limited in [
            VetroOpticalPolicy(reduceTransparency: true),
            VetroOpticalPolicy(increasedContrast: true),
            VetroOpticalPolicy(lowPower: true)
        ] {
            #expect(VetroPrism(in: limited) == .plain)
        }
    }

    @Test("Motion has the two times of the brand, and nothing moves with Reduce Motion [control:kit-motion-scale]")
    func motionScale() {
        #expect(KitMotion.quick.duration == 0.18)
        #expect(KitMotion.settle.duration == 0.52)
        for motion in KitMotion.allCases {
            #expect(motion.animation(in: VetroOpticalPolicy()) != nil)
            #expect(motion.animation(in: VetroOpticalPolicy(reduceMotion: true)) == nil)
        }
        #expect(KitMotion.settle.animation(in: VetroOpticalPolicy(lowPower: true)) == nil)
        #expect(KitMotion.quick.animation(in: VetroOpticalPolicy(lowPower: true)) != nil)
    }
}
