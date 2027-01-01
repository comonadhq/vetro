import Foundation
import SwiftUI
import Testing
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

@Suite("Motion and material in Vetro")
struct VetroOpticalPolicyTests {
    @Test("Accessibility preferences change materials and movement independently")
    func accessibility() {
        let standard = VetroOpticalPolicy()
        #expect(standard.motion == .full)
        #expect(standard.glass)
        let still = VetroOpticalPolicy(reduceMotion: true)
        #expect(still.motion == .still)
        #expect(still.glass)
        #expect(!VetroOpticalPolicy(reduceTransparency: true).glass)
        #expect(!VetroOpticalPolicy(increasedContrast: true).glass)
    }

    @Test("Heat, power and visibility limit effects even when Reduce Motion is off")
    func resources() {
        #expect(VetroOpticalPolicy(lowPower: true).motion == .reduced)
        #expect(VetroOpticalPolicy(thermal: .fair).motion == .reduced)
        for policy in [
            VetroOpticalPolicy(active: false), VetroOpticalPolicy(thermal: .serious),
            VetroOpticalPolicy(thermal: .critical, lowPower: true)
        ] {
            #expect(policy.motion == .still)
            #expect(policy.meterInterval == nil)
        }
        #expect(VetroOpticalPolicy().meterInterval == .milliseconds(80))
        #expect(VetroOpticalPolicy(reduceMotion: true).meterInterval == .milliseconds(250))
    }
}
