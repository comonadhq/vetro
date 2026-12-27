import CoreProtocol
import Foundation
import Testing

@Suite("The Pencil on the Wire")
struct PencilProtocolTests {
    private static let sample = PencilSample(
        point: TouchPoint(x: 1, y: 0),
        pressure: 0x0102,
        altitude: 0x0304,
        azimuth: 0x0506
    )

    @Test("A Pencil message has a phase, a count and 14 bytes for each sample [control:pencil-wire]")
    func messagesKeepTheirBytes() throws {
        #expect(ProtocolFeatureSet.pencil.rawValue == UInt64(1) << 35)
        let bytes: [UInt8] = [0x3F, 0x80, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6]
        for (input, head) in [
            (PencilInput.hover(Self.sample), [UInt8(22), 1, 1]),
            (.down([Self.sample]), [22, 2, 1]),
            (.move([Self.sample, Self.sample]), [22, 3, 2]),
            (.up([Self.sample]), [22, 4, 1]),
            (.cancel, [22, 5, 0]),
            (.leave, [22, 6, 0])
        ] {
            let event = InputEvent.device(.pencil(input))
            let expected = head + (0 ..< input.samples.count).flatMap { _ in bytes }
            #expect(try event.encode() == Data(expected))
            #expect(try InputEvent.decode(Data(expected)) == event)
        }
        for wrong in [
            [22, 1, 0],
            [22, 2, 0],
            [22, 5, 1] + bytes,
            [22, 1, 2] + bytes + bytes,
            [22, 7, 0],
            [22, 3, 2] + bytes
        ] {
            #expect(throws: ProtocolError.self) { _ = try InputEvent.decode(Data(wrong)) }
        }
    }

    @Test("A message holds 32 samples at most [control:pencil-wire-limit]")
    func messageHasALimit() throws {
        let full = InputEvent.device(.pencil(.move(Array(repeating: Self.sample, count: 32))))
        #expect(try full.encode().count == 3 + 32 * 14)
        #expect(try InputEvent.decode(full.encode()) == full)
        let tooMany = InputEvent.device(.pencil(.move(Array(repeating: Self.sample, count: 33))))
        #expect(throws: ProtocolError.self) { _ = try tooMany.encode() }
    }

    @Test("A Host takes the Pencil only from a phone that agreed to bit 35 [control:pencil-negotiated]")
    func hostNeedsTheFeature() throws {
        let input = try SurfaceInput(surfaceRevision: 1, event: .device(.pencil(.cancel)))
        let frame = try WireFrame(channel: .input, payload: input.encode())
        for (features, isTaken) in [(ProtocolFeatureSet.v1Baseline, true), (.v1Baseline.subtracting(.pencil), false)] {
            var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
            try machine.completeHandshake(peerID: "ipad", inputEnabled: true)
            let hello = HelloPayload(deviceName: "iPad", supportsHEVC: true, features: features)
            _ = try machine.handleIncomingFrame(WireFrame(
                channel: .control,
                payload: ControlMessage.hello(hello).encode()
            ))
            #expect((try? machine.handleIncomingFrame(frame)) == (isTaken ? .acceptInput(input) : nil))
        }
    }

    @Test("Angles and pressure outside their range stay inside [control:pencil-sample-range]")
    func sampleStaysInRange() {
        func sample(_ pressure: Double, _ altitude: Double, _ azimuth: Double) -> PencilSample {
            PencilSample(
                point: TouchPoint(x: 0, y: 0),
                pressure: pressure,
                altitudeAngle: altitude,
                azimuthAngle: azimuth
            )
        }
        let full = sample(1.5, .pi, 2 * .pi)
        #expect([full.pressure, full.altitude, full.azimuth] == [.max, .max, 0])
        let low = sample(-1, -1, -.pi)
        #expect([low.pressure, low.altitude, low.azimuth] == [0, 0, 32768])
        let wrong = sample(.nan, .infinity, .nan)
        #expect([wrong.pressure, wrong.altitude, wrong.azimuth] == [0, 0, 0])
    }
}
