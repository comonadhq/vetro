import Foundation

public enum SimulatorState: UInt8, CaseIterable, Equatable, Sendable {
    case notInFront = 0
    case ready = 1
    case needsNewerXcode = 2
}

public enum DeviceMessage: Equatable, Sendable {
    case simulatorState(SimulatorState)

    enum Tag: UInt8 {
        case simulatorState = 140
    }

    var isSentByHost: Bool {
        switch self {
        case .simulatorState: true
        }
    }

    var feature: (feature: ProtocolFeatureSet, name: String) {
        switch self {
        case .simulatorState: (.simulatorFingers, "simulatorFingers")
        }
    }

    func encode(into writer: inout BinaryWriter) {
        switch self {
        case let .simulatorState(state):
            writer.writeUInt8(Tag.simulatorState.rawValue)
            writer.writeUInt8(state.rawValue)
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
        }
    }
}
