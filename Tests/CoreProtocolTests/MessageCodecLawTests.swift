import Foundation
import Testing
@testable import CoreProtocol

@Suite("Control, Input, and Media Codec Round-Trip Laws")
struct MessageCodecLawTests {
    @Test("ControlMessage round-trip law", arguments: [
        ControlMessage.hello(protocolVersion: 1, deviceName: "Alex iPhone", supportsHEVC: true),
        ControlMessage.welcome(
            protocolVersion: 1,
            hostName: "Studio Mac",
            displays: [DisplayDescriptor(id: 1, name: "Main", width: 2560, height: 1440, scaleFactor: 2)],
            inputEnabled: true
        ),
        ControlMessage.selectDisplay(displayID: 42),
        ControlMessage.focusWindow(windowID: nil),
        ControlMessage.focusWindow(windowID: 99),
        ControlMessage.setInputEnabled(false),
        ControlMessage.requestKeyframe,
        ControlMessage.ping(timestampMs: 1_700_000_000_000),
        ControlMessage.pong(timestampMs: 1_700_000_000_012),
        ControlMessage.clipboardText("copied text"),
        ControlMessage.revokeSession(reason: "owner revoked device")
    ])
    func controlMessageRoundTrips(message: ControlMessage) throws {
        let encoded = try message.encode()
        let decoded = try ControlMessage.decode(encoded)
        #expect(decoded == message)
    }

    @Test("InputEvent round-trip law", arguments: [
        InputEvent.pointerMove(normalizedX: 0.0, normalizedY: 1.0),
        InputEvent.pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.25),
        InputEvent.scroll(deltaX: -12.5, deltaY: 34.25, isPrecise: true),
        InputEvent.key(scancode: 0x06, isDown: true, modifiers: [.command, .shift]),
        InputEvent.dictatedText("ship vetro m0"),
        InputEvent.systemAction(.missionControl)
    ])
    func inputEventRoundTrips(event: InputEvent) throws {
        let encoded = try event.encode()
        let decoded = try InputEvent.decode(encoded)
        #expect(decoded == event)
    }

    @Test("Out-of-bounds or NaN pointer coordinates fail validation", arguments: [
        Float(-0.01),
        Float(1.01),
        Float.nan,
        Float.infinity
    ])
    func invalidPointerCoordinateRejected(badX: Float) {
        #expect(throws: ProtocolError.self) {
            _ = try InputEvent.pointerMove(normalizedX: badX, normalizedY: 0.5).encode()
        }
    }

    @Test("VideoFramePacket and AudioFramePacket round-trip cleanly")
    func mediaPacketsRoundTrip() throws {
        let video = try VideoFramePacket(
            sequence: 7,
            timestampUs: 16666,
            codec: .hevc,
            isKeyframe: true,
            width: 1920,
            height: 1080,
            payload: Data([0x00, 0x00, 0x00, 0x01, 0x40])
        )
        #expect(try VideoFramePacket.decode(video.encode()) == video)

        let audio = try AudioFramePacket(
            sequence: 19,
            timestampUs: 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data([0xAA, 0xBB, 0xCC])
        )
        #expect(try AudioFramePacket.decode(audio.encode()) == audio)
    }
}
