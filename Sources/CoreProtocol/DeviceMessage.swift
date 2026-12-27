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
    case holding(Bool)
    case letGo
    case companion(id: UUID, revision: UInt64, CompanionCommand)
    case companionResult(id: UUID, CompanionResult)
    case requestMacHardwareIcon
    case macHardwareIcon(MacHardwareIcon)

    enum Tag: UInt8 {
        case simulatorState = 140
        case microphoneListeners = 141
        case microphone = 142
        case holding = 143
        case letGo = 144
        case companion = 145
        case companionResult = 146
        case requestMacHardwareIcon = 147
        case macHardwareIcon = 148
    }

    var isSentByHost: Bool {
        switch self {
        case .simulatorState, .microphoneListeners, .letGo, .companionResult, .macHardwareIcon: true
        case .microphone, .holding, .companion, .requestMacHardwareIcon: false
        }
    }

    var feature: (feature: ProtocolFeatureSet, name: String) {
        switch self {
        case .simulatorState: (.simulatorFingers, "simulatorFingers")
        case .microphoneListeners, .microphone: (.microphone, "microphone")
        case .holding, .letGo: (.gamepad, "gamepad")
        case .companion, .companionResult: (.companion, "companion")
        case .requestMacHardwareIcon, .macHardwareIcon: (.macHardwareIcon, "macHardwareIcon")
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
        case let .holding(isHolding):
            writer.writeUInt8(Tag.holding.rawValue)
            writer.writeBool(isHolding)
        case .letGo:
            writer.writeUInt8(Tag.letGo.rawValue)
        case let .companion(id, revision, command):
            writer.writeUInt8(Tag.companion.rawValue)
            writer.writeUUID(id)
            writer.writeUInt64(revision)
            try command.encode(into: &writer)
        case let .companionResult(id, result):
            writer.writeUInt8(Tag.companionResult.rawValue)
            writer.writeUUID(id)
            writer.writeUInt8(result.rawValue)
        case .requestMacHardwareIcon:
            writer.writeUInt8(Tag.requestMacHardwareIcon.rawValue)
        case let .macHardwareIcon(icon):
            writer.writeUInt8(Tag.macHardwareIcon.rawValue)
            try writer.writeLengthPrefixedBytes(icon.png, maxBytes: MacHardwareIcon.maxBytes)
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
        case .holding:
            return try .holding(reader.readBool())
        case .letGo:
            return .letGo
        case .companion:
            return try .companion(
                id: reader.readUUID(),
                revision: reader.readUInt64(),
                CompanionCommand.decode(&reader)
            )
        case .companionResult:
            let id = try reader.readUUID()
            guard let result = try CompanionResult(rawValue: reader.readUInt8()) else {
                throw .valueOutOfRange("unknown assistant result")
            }
            return .companionResult(id: id, result)
        case .requestMacHardwareIcon:
            return .requestMacHardwareIcon
        case .macHardwareIcon:
            let png = try reader.readLengthPrefixedBytes(maxBytes: MacHardwareIcon.maxBytes)
            return try .macHardwareIcon(MacHardwareIcon(png: png))
        }
    }
}

extension ControlMessage {
    func encodeDeviceMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        guard case let .device(message) = self else {
            return false
        }
        try message.encode(into: &writer)
        return true
    }
}
