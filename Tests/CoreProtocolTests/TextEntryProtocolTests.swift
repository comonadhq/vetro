import CoreProtocol
import Foundation
import Testing

@Suite("Text Entry Protocol Tests")
struct TextEntryProtocolTests {
    @Test("Typed text keeps each character and each line break on the wire [control:typed-text-wire]")
    func typedTextKeepsItsLineBreaks() throws {
        for text in ["naïve café 😀", "one\ntwo\n\n\tthree", "你好，世界", "👨‍👩‍👧‍👦"] {
            let encoded = try InputEvent.typedText(text).encode()
            #expect(encoded.first == 8)
            #expect(try InputEvent.decode(encoded) == .typedText(text))
        }
        let largest = String(repeating: "a", count: InputEvent.maxDictatedBytes)
        #expect(try InputEvent.decode(InputEvent.typedText(largest).encode()) == .typedText(largest))
        #expect(throws: ProtocolError.valueOutOfRange("string exceeds 4096 UTF-8 bytes")) {
            _ = try InputEvent.typedText(largest + "a").encode()
        }
    }

    @Test("A text focus report has a field number and a place, and no text [control:text-focus-wire]")
    func textFocusHasNoText() throws {
        let place = try TextCursorPlace(surfaceRevision: 7, left: 0.25, top: 0.5, right: 0.25, bottom: 0.52)
        let report = try ControlMessage.textFocus(TextFocus(field: 3, isOneLine: true, cursor: place)).encode()
        #expect(report.count == 1 + 1 + 4 + 1 + 1 + 8 + 16)
        #expect(report.first == 56)

        for focus in [
            nil,
            TextFocus(field: 4, isOneLine: false, cursor: nil),
            TextFocus(field: 3, isOneLine: true, cursor: place)
        ] {
            let encoded = try ControlMessage.textFocus(focus).encode()
            #expect(try ControlMessage.decode(encoded) == .textFocus(focus))
        }
        #expect(try ControlMessage.textFocus(nil).encode() == Data([56, 0]))
    }

    @Test(
        "A place outside the shown surface is refused",
        arguments: [
            [-0.1, 0.5, 0.2, 0.6], [0.5, -0.1, 0.5, 0.6], [0.9, 0.5, 1.1, 0.6], [0.5, 0.9, 0.5, 1.1],
            [0.5, 0.5, 0.4, 0.6], [0.5, 0.5, 0.5, 0.4], [.nan, 0.5, 0.5, 0.6]
        ] as [[Float]]
    )
    func placeOutsideTheSurfaceIsRefused(edges: [Float]) {
        #expect(throws: ProtocolError.valueOutOfRange("text cursor place")) {
            _ = try TextCursorPlace(
                surfaceRevision: 1,
                left: edges[0],
                top: edges[1],
                right: edges[2],
                bottom: edges[3]
            )
        }
    }

    @Test("Only a Host that agreed on bit 15 can report the text focus [control:text-focus-negotiation]")
    func textFocusNeedsTheAgreedFeatureAndTheHostDirection() throws {
        #expect(ProtocolFeatureSet.textEntry.rawValue == UInt64(1) << 15)
        let message = ControlMessage.textFocus(TextFocus(field: 1, isOneLine: true, cursor: nil))
        let frame = try WireFrame(channel: .control, payload: message.encode())

        var current = try client(hostFeatures: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptControl(message))

        var older = try client(hostFeatures: .v1Baseline.subtracting(.textEntry))
        #expect(throws: ProtocolError.invalidState(expected: "textEntry", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try host.handleIncomingFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)).encode()
        ))
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(frame)
        }
    }

    private func client(hostFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .client, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try machine.handleIncomingFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: hostFeatures)
            ).encode()
        ))
        return machine
    }
}
