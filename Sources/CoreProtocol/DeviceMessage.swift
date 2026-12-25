import Foundation

public enum SimulatorState: UInt8, CaseIterable, Equatable, Sendable {
    case notInFront = 0
    case ready = 1
    case needsNewerXcode = 2
}

public enum DeviceMessage: Equatable, Sendable {
    case simulatorState(SimulatorState)
    case microphoneListeners(MicrophoneListeners)
    case microphone(isOn: Bool, revision: UInt32)

    enum Tag: UInt8 {
        case simulatorState = 140
        case microphoneListeners = 141
        case microphone = 142
    }

    var isSentByHost: Bool {
        switch self {
        case .simulatorState, .microphoneListeners: true
        case .microphone: false
        }
    }

    var feature: (feature: ProtocolFeatureSet, name: String) {
        switch self {
        case .simulatorState: (.simulatorFingers, "simulatorFingers")
        case .microphoneListeners, .microphone: (.microphone, "microphone")
        }
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        switch self {
        case let .simulatorState(state):
            writer.writeUInt8(Tag.simulatorState.rawValue)
            writer.writeUInt8(state.rawValue)
        case let .microphoneListeners(listeners):
            writer.writeUInt8(Tag.microphoneListeners.rawValue)
            try listeners.encode(into: &writer)
        case let .microphone(isOn, revision):
            writer.writeUInt8(Tag.microphone.rawValue)
            writer.writeBool(isOn)
            writer.writeUInt32(revision)
        }
    }

    static func decode(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .simulatorState:
            let byte = try reader.readUInt8()
            guard let state = SimulatorState(rawValue: byte) else {
                throw .valueOutOfRange("unknown Simulator state \(byte)")
            }
            return .simulatorState(state)
        case .microphoneListeners:
            return try .microphoneListeners(MicrophoneListeners.decode(&reader))
        case .microphone:
            return try .microphone(isOn: reader.readBool(), revision: reader.readUInt32())
        }
    }
}
