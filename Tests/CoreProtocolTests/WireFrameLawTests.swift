import Foundation
import Testing
@testable import CoreProtocol

@Suite("WireFrame Framing Laws and Bounds")
struct WireFrameLawTests {
    @Test("WireFrame encode/decode round-trip law across all channels", arguments: ChannelKind.allCases)
    func wireFrameRoundTrips(channel: ChannelKind) throws {
        let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, channel.rawValue])
        let frame = try WireFrame(channel: channel, flags: 0x05, payload: payload)
        let encoded = frame.encode()
        let decoded = try WireFrame.decode(encoded)
        #expect(decoded == frame)
    }

    @Test("Stream extraction handles split chunks and back-to-back frames cleanly")
    func streamExtractionReassemblesSplitChunks() throws {
        let first = try WireFrame(channel: .control, payload: Data("ping".utf8))
        let second = try WireFrame(channel: .input, payload: Data([1, 2, 3, 4]))
        let combined = first.encode() + second.encode()

        var buffer = Data(combined.prefix(8))
        let partial = try WireFrame.extractFrames(from: &buffer)
        #expect(partial.isEmpty)
        #expect(buffer.count == 8)

        buffer.append(combined.dropFirst(8))
        let completed = try WireFrame.extractFrames(from: &buffer)
        #expect(completed == [first, second])
        #expect(buffer.isEmpty)
    }

    @Test("Oversized frame header is rejected before payload arrives")
    func oversizedHeaderRejectedEarly() {
        var writer = BinaryWriter()
        writer.writeUInt8(ChannelKind.input.rawValue)
        writer.writeUInt8(0)
        writer.writeUInt32(UInt32(ChannelKind.input.maxPayloadBytes + 1))

        var buffer = writer.data
        #expect(throws: ProtocolError.payloadTooLarge(
            channel: .input,
            maxBytes: ChannelKind.input.maxPayloadBytes,
            actual: ChannelKind.input.maxPayloadBytes + 1
        )) {
            _ = try WireFrame.extractFrames(from: &buffer)
        }
    }

    @Test("Unknown channel byte fails decoding")
    func unknownChannelRejected() {
        var buffer = Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(throws: ProtocolError.unknownChannel(0xFF)) {
            _ = try WireFrame.extractFrames(from: &buffer)
        }
    }

    @Test("Control and input route to control WebSocket lane while media routes to media lane")
    func webSocketLaneSeparation() {
        #expect(ChannelKind.control.webSocketLane == .control)
        #expect(ChannelKind.input.webSocketLane == .control)
        #expect(ChannelKind.video.webSocketLane == .media)
        #expect(ChannelKind.audio.webSocketLane == .media)
        #expect(ChannelKind.bulk.webSocketLane == .media)
    }
}
