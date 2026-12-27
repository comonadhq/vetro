import CoreProtocol
import Foundation
import Testing

@Suite("The phone microphone on the wire")
struct MicrophoneProtocolTests {
    @Test("The list of listeners and the answer keep their bytes [control:mic-wire]")
    func messagesKeepTheirBytes() throws {
        #expect(ProtocolFeatureSet.microphone.rawValue == UInt64(1) << 37)
        let listeners = MicrophoneListeners(revision: 258, all: [MicrophoneListener(id: 9, name: "Ab"), .others])
        for (message, bytes) in [
            (
                DeviceMessage.microphoneListeners(listeners),
                [UInt8(141), 0, 0, 1, 2, 0, 2, 0, 0, 0, 9, 0, 2, 65, 98, 0, 0, 0, 0, 0, 0]
            ),
            (
                .microphoneListeners(MicrophoneListeners(revision: 1, endsConsent: true, all: [])),
                [141, 0, 0, 0, 1, 1, 0]
            ),
            (.microphone(isOn: true, revision: 3), [142, 1, 0, 0, 0, 3]),
            (.microphone(isOn: false, revision: 0), [142, 0, 0, 0, 0, 0])
        ] {
            #expect(try ControlMessage.device(message).encode() == Data(bytes))
            #expect(try ControlMessage.decode(Data(bytes)) == .device(message))
        }
        let tooMany = Data([141, 0, 0, 0, 1, 0, 9] + [UInt8](repeating: 0, count: 54))
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(tooMany) }
    }

    @Test("A long list ends with an unknown app, and a long name is cut [control:mic-list]")
    func longListsStayStrict() throws {
        let apps = (UInt32(0) ..< 9).map { MicrophoneListener(id: $0 + 1, name: "App \($0)") }
        let list = MicrophoneListeners(revision: 1, all: apps)
        #expect(list.all == apps.prefix(7) + [.others])
        #expect(MicrophoneListeners(revision: 1, all: Array(apps.prefix(8))).all.count == 8)
        #expect(MicrophoneListener(id: 1, name: String(repeating: "é", count: 60)).name?.utf8.count == 96)
        #expect(MicrophoneListener(id: 0, name: " \n") == .others)
        let message = ControlMessage.device(.microphoneListeners(list))
        #expect(try ControlMessage.decode(message.encode()) == message)
    }

    @Test("A Host takes a voice packet only from a phone that agreed to bit 37 [control:mic-negotiated]")
    func hostNeedsTheFeature() throws {
        let packet = try AudioFramePacket.voice(sequence: 1, timestampUs: 2, payload: Data([3]))
        #expect(packet.isVoice)
        let voice = try WireFrame(channel: .audio, payload: packet.encode())
        let answer = try WireFrame(
            channel: .control,
            payload: ControlMessage.device(.microphone(isOn: true, revision: 1)).encode()
        )
        #expect(!ProtocolFeatureSet.v1Baseline.contains(.microphone))
        let ready = ProtocolFeatureSet.v1Baseline.union(.microphone)
        for features in [ready, .v1Baseline] {
            var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: ready)
            try machine.completeHandshake(peerID: "phone", inputEnabled: true)
            #expect(throws: ProtocolError.self) { _ = try machine.handleIncomingFrame(voice) }
            let hello = HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)
            _ = try machine.handleIncomingFrame(WireFrame(
                channel: .control,
                payload: ControlMessage.hello(hello).encode()
            ))
            let isKnown = features.contains(.microphone)
            #expect((try? machine.handleIncomingFrame(voice)) == (isKnown ? .acceptMedia(.acceptAudio(packet)) : nil))
            #expect(((try? machine.handleIncomingFrame(answer)) != nil) == isKnown)
        }
    }
}
