import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The Strokes of the Pencil")
struct PencilStrokeEngineTests {
    @Test("A stroke sends each sample one time and lifts one time [control:pencil-engine-stroke]")
    func strokeSendsEachSample() {
        var engine = PencilStrokeEngine()
        #expect(engine.hovered(sample(1)) == [.device(.pencil(.hover(sample(1))))])
        #expect(engine.began([sample(2)]) == [.device(.pencil(.down([sample(2)])))])
        #expect(engine.hovered(sample(1)).isEmpty)
        #expect(engine.left().isEmpty)
        #expect(engine.moved([sample(3), sample(4)]) == [.device(.pencil(.move([sample(3), sample(4)])))])
        #expect(engine.ended([sample(5), sample(6)]) == [.device(.pencil(.up([sample(5), sample(6)])))])
        #expect(engine.ended([sample(7)]).isEmpty)
        #expect(engine.moved([sample(7)]).isEmpty)
        #expect(engine.left() == [.device(.pencil(.leave))])
        #expect(engine.left().isEmpty)
        #expect(engine == PencilStrokeEngine())
    }

    @Test("More than 32 samples go out in order, in more messages [control:pencil-engine-long]")
    func longMovesAreSplit() {
        var engine = PencilStrokeEngine()
        let samples = (0 ..< 70).map(sample)
        for events in [engine.began(samples), engine.moved(samples), engine.ended(samples)] {
            let inputs = events.compactMap { event -> PencilInput? in
                if case let .device(.pencil(input)) = event { input } else { nil }
            }
            #expect(inputs.flatMap(\.samples) == samples)
            #expect(inputs.allSatisfy { (1 ... PencilInput.maxSamples).contains($0.samples.count) })
        }
        #expect(engine.mode == .near)
    }

    @Test("A cancel lifts one time, and it needs a stroke [control:pencil-engine-cancel]")
    func cancelNeedsAStroke() {
        var engine = PencilStrokeEngine()
        #expect(engine.cancelled().isEmpty)
        _ = engine.began([sample(1)])
        #expect(engine.cancelled() == [.device(.pencil(.cancel))])
        #expect(engine.cancelled().isEmpty)
        _ = engine.began([sample(1)])
        #expect(engine.ended([]) == [.device(.pencil(.cancel))])
    }

    private func sample(_ number: Int) -> PencilSample {
        PencilSample(
            point: TouchPoint(x: Float(number) / 100, y: 0.5),
            pressure: 0.5,
            altitudeAngle: 1,
            azimuthAngle: 1
        )
    }
}
