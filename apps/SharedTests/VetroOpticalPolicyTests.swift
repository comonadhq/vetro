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
    @Test("The pill highlight tracks the pointer within six degrees and stops on exit or reduced motion")
    func pill() {
        let size = CGSize(width: 200, height: 48)
        let policy = VetroOpticalPolicy()
        let corner = CGPoint(x: size.width, y: size.height)
        #expect(policy.highlightDegrees(at: .zero, in: size) == -6)
        #expect(policy.highlightDegrees(at: CGPoint(x: 100, y: 24), in: size) == 0)
        #expect(policy.highlightDegrees(at: corner, in: size) == 6)
        #expect(policy.highlightDegrees(at: CGPoint(x: 500, y: 50), in: size) == 6)
        #expect(policy.highlightDegrees(at: nil, in: size) == nil)
        #expect(policy.highlightDegrees(at: corner, in: .zero) == nil)
        for limited in [
            VetroOpticalPolicy(reduceMotion: true), VetroOpticalPolicy(lowPower: true),
            VetroOpticalPolicy(reduceTransparency: true), VetroOpticalPolicy(increasedContrast: true),
            VetroOpticalPolicy(active: false), VetroOpticalPolicy(thermal: .fair)
        ] {
            #expect(limited.highlightDegrees(at: corner, in: size) == nil)
        }
    }

    @Test("The right pane shifts the scale by the same fraction of its thickness at every size")
    func refraction() {
        for width: CGFloat in [16, 28, 112, 384] {
            let thickness = width * 107.9 / 384
            #expect(abs(VetroMarkShape.refraction(at: width) / thickness - 0.157) < 0.000001)
        }
    }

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

    @Test("The two panes meet the original silhouette when open and keep a gap during the fold")
    func mark() {
        let bounds = CGRect(x: 64, y: 138, width: 384, height: 272)
        let original = VetroMarkShape().path(in: bounds)
        #expect(original.contains(CGPoint(x: 150, y: 190)))
        #expect(original.contains(CGPoint(x: 350, y: 190)))
        #expect(!original.contains(CGPoint(x: 256, y: 190)))
        for step in 0 ... 10 {
            let fraction = CGFloat(step) / 10
            let base = VetroMarkShape(pane: .base, open: fraction).path(in: bounds)
            let lid = VetroMarkShape(pane: .lid, open: fraction).path(in: bounds)
            #expect(bounds.contains(base.boundingRect))
            #expect(bounds.contains(lid.boundingRect))
            #expect(!base.cgPath.intersects(lid.cgPath))
        }
    }
}
