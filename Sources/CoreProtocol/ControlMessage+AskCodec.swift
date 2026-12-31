import Foundation

private enum AskRequestKind: UInt8 {
    case start = 1
    case choose = 2
    case text = 3
    case alive = 4
    case stop = 5
    case locate = 6
}

private enum AskStateKind: UInt8 {
    case looking = 1
    case choose = 2
    case needsText = 3
    case proposed = 4
    case ended = 5
}

private enum AskActionKind: UInt8 {
    case press = 1
    case turnOn = 2
    case turnOff = 3
    case type = 4
}

private enum AskEndKind: UInt8, CaseIterable {
    case done = 1
    case unconfirmed = 2
    case denied = 3
    case stopped = 4
    case changed = 5
    case nothingFound = 6
    case unclear = 7
    case alreadySet = 8
    case forYourFinger = 9
    case turnedOff = 10
    case protectedApp = 11
    case noWindow = 12
    case notInPicture = 13
    case modelNotOnThisMac = 14
    case modelTurnedOff = 15
    case modelNotReady = 16
    case otherLanguage = 17
    case modelRefused = 18
    case fingerTookOver = 19
    case lost = 20
    case failed = 21
    case blocked = 22
    case otherRequestOpen = 23

    private static let plain: [Self: AskEnd] = [
        .done: .done, .unconfirmed: .unconfirmed, .denied: .denied, .stopped: .stopped, .changed: .changed,
        .nothingFound: .nothingFound, .unclear: .unclear, .alreadySet: .alreadySet, .turnedOff: .turnedOff,
        .protectedApp: .protectedApp, .noWindow: .noWindow, .notInPicture: .notInPicture,
        .modelNotOnThisMac: .modelNotOnThisMac, .modelTurnedOff: .modelTurnedOff, .modelNotReady: .modelNotReady,
        .otherLanguage: .otherLanguage, .modelRefused: .modelRefused, .fingerTookOver: .fingerTookOver,
        .lost: .lost, .failed: .failed, .otherRequestOpen: .otherRequestOpen
    ]

    var plainEnd: AskEnd? {
        Self.plain[self]
    }

    init?(_ end: AskEnd) {
        switch end {
        case .forYourFinger: self = .forYourFinger
        case .blocked: self = .blocked
        default:
            guard let kind = Self.plain.first(where: { $0.value == end })?.key else {
                return nil
            }
            self = kind
        }
    }
}

extension ControlMessage {
    func encodeAskMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .askRequest(id, request):
            writer.writeUInt8(Tag.askRequest.rawValue)
            writer.writeUUID(id)
            try Self.encodeAskRequest(request, into: &writer)
        case let .askState(id, state):
            writer.writeUInt8(Tag.askState.rawValue)
            writer.writeUUID(id)
            try Self.encodeAskState(state, into: &writer)
        case let .askReadiness(isOn):
            writer.writeUInt8(Tag.askReadiness.rawValue)
            writer.writeBool(isOn)
        case let .macPrompt(prompt):
            writer.writeUInt8(Tag.macPrompt.rawValue)
            writer.writeUInt8(prompt?.rawValue ?? 0)
        case let .leaveField(message):
            Self.encodeLeaveField(message, into: &writer)
        case let .passwordFill(message):
            Self.encodePasswordFill(message, into: &writer)
        case let .biometricReconfirm(message):
            Self.encodeBiometricReconfirm(message, into: &writer)
        default:
            return false
        }
        return true
    }

    static func decodeAskBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .askRequest: try .askRequest(id: reader.readUUID(), decodeAskRequest(&reader))
        case .askState: try .askState(id: reader.readUUID(), decodeAskState(&reader))
        case .askReadiness: try .askReadiness(isOn: reader.readBool())
        case .macPrompt: try .macPrompt(decodeMacPrompt(&reader))
        case .leaveField: try .leaveField(decodeLeaveField(&reader))
        case .passwordFill: try .passwordFill(decodePasswordFill(&reader))
        case .biometricReconfirm: try .biometricReconfirm(decodeBiometricReconfirm(&reader))
        default: nil
        }
    }

    private static func decodeMacPrompt(_ reader: inout BinaryReader) throws(ProtocolError) -> MacPrompt? {
        let raw = try reader.readUInt8()
        guard raw != 0 else {
            return nil
        }
        guard let prompt = MacPrompt(rawValue: raw) else {
            throw .valueOutOfRange("unknown Mac prompt \(raw)")
        }
        return prompt
    }

    static func encodeAskStep(_ step: AskStep, into writer: inout BinaryWriter) throws(ProtocolError) {
        try writer.writeString(step.app, maxBytes: JobWireLimits.maxNameBytes)
        try encodeAskTarget(step.target, into: &writer)
        writer.writeBool(step.isFoundByAI)
        switch step.action {
        case .press: writer.writeUInt8(AskActionKind.press.rawValue)
        case .turnOn: writer.writeUInt8(AskActionKind.turnOn.rawValue)
        case .turnOff: writer.writeUInt8(AskActionKind.turnOff.rawValue)
        case let .type(text):
            writer.writeUInt8(AskActionKind.type.rawValue)
            try writer.writeString(text, maxBytes: AskWireLimits.maxTypedBytes)
        }
    }

    static func decodeAskStep(_ reader: inout BinaryReader) throws(ProtocolError) -> AskStep {
        let app = try reader.readString(maxBytes: JobWireLimits.maxNameBytes)
        let target = try decodeAskTarget(&reader)
        let isFoundByAI = try reader.readBool()
        let raw = try reader.readUInt8()
        guard let kind = AskActionKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown ask action \(raw)")
        }
        let action: AskAction = switch kind {
        case .press: .press
        case .turnOn: .turnOn
        case .turnOff: .turnOff
        case .type: try .type(reader.readString(maxBytes: AskWireLimits.maxTypedBytes))
        }
        return try AskStep(app: app, target: target, action: action, isFoundByAI: isFoundByAI)
    }

    private static func encodeAskRequest(
        _ request: AskRequest,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch request {
        case let .start(text):
            writer.writeUInt8(AskRequestKind.start.rawValue)
            try writer.writeString(text.value, maxBytes: AskWireLimits.maxRequestBytes)
        case let .locate(text):
            writer.writeUInt8(AskRequestKind.locate.rawValue)
            try writer.writeString(text.value, maxBytes: AskWireLimits.maxRequestBytes)
        case let .choose(index):
            writer.writeUInt8(AskRequestKind.choose.rawValue)
            writer.writeUInt8(index)
        case let .text(text):
            writer.writeUInt8(AskRequestKind.text.rawValue)
            try writer.writeString(text, maxBytes: AskWireLimits.maxTypedBytes)
        case .alive:
            writer.writeUInt8(AskRequestKind.alive.rawValue)
        case .stop:
            writer.writeUInt8(AskRequestKind.stop.rawValue)
        }
    }

    private static func decodeAskRequest(_ reader: inout BinaryReader) throws(ProtocolError) -> AskRequest {
        let raw = try reader.readUInt8()
        guard let kind = AskRequestKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown ask request \(raw)")
        }
        switch kind {
        case .start:
            return try .start(AskText(reader.readString(maxBytes: AskWireLimits.maxRequestBytes)))
        case .locate:
            return try .locate(AskText(reader.readString(maxBytes: AskWireLimits.maxRequestBytes)))
        case .choose:
            let index = try reader.readUInt8()
            guard Int(index) < AskWireLimits.choiceCount.upperBound else {
                throw .valueOutOfRange("ask choice out of range")
            }
            return .choose(index)
        case .text:
            return try .text(reader.readString(maxBytes: AskWireLimits.maxTypedBytes))
        case .alive:
            return .alive
        case .stop:
            return .stop
        }
    }

    private static func encodeAskState(_ state: AskState, into writer: inout BinaryWriter) throws(ProtocolError) {
        switch state {
        case .looking:
            writer.writeUInt8(AskStateKind.looking.rawValue)
        case let .choose(targets):
            guard AskWireLimits.choiceCount.contains(targets.count) else {
                throw .valueOutOfRange("ask choices out of range")
            }
            writer.writeUInt8(AskStateKind.choose.rawValue)
            writer.writeUInt8(UInt8(targets.count))
            for target in targets {
                try encodeAskTarget(target, into: &writer)
            }
        case let .needsText(target):
            writer.writeUInt8(AskStateKind.needsText.rawValue)
            try encodeAskTarget(target, into: &writer)
        case .proposed:
            writer.writeUInt8(AskStateKind.proposed.rawValue)
        case let .ended(end):
            writer.writeUInt8(AskStateKind.ended.rawValue)
            try encodeAskEnd(end, into: &writer)
        }
    }

    private static func decodeAskState(_ reader: inout BinaryReader) throws(ProtocolError) -> AskState {
        let raw = try reader.readUInt8()
        guard let kind = AskStateKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown ask state \(raw)")
        }
        switch kind {
        case .looking:
            return .looking
        case .choose:
            let count = try Int(reader.readUInt8())
            guard AskWireLimits.choiceCount.contains(count) else {
                throw .valueOutOfRange("ask choices out of range")
            }
            var targets: [AskTarget] = []
            for _ in 0 ..< count {
                try targets.append(decodeAskTarget(&reader))
            }
            return .choose(targets)
        case .needsText:
            return try .needsText(decodeAskTarget(&reader))
        case .proposed:
            return .proposed
        case .ended:
            return try .ended(decodeAskEnd(&reader))
        }
    }

    private static func encodeAskEnd(_ end: AskEnd, into writer: inout BinaryWriter) throws(ProtocolError) {
        guard let kind = AskEndKind(end) else {
            throw .valueOutOfRange("unknown ask end")
        }
        writer.writeUInt8(kind.rawValue)
        switch end {
        case let .forYourFinger(target, isFoundByAI):
            try encodeAskTarget(target, into: &writer)
            writer.writeBool(isFoundByAI)
        case let .blocked(reason): writer.writeUInt8(reason.rawValue)
        default: break
        }
    }

    private static func decodeAskEnd(_ reader: inout BinaryReader) throws(ProtocolError) -> AskEnd {
        let raw = try reader.readUInt8()
        guard let kind = AskEndKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown ask end \(raw)")
        }
        if let end = kind.plainEnd {
            return end
        }
        guard kind == .blocked else {
            return try .forYourFinger(decodeAskTarget(&reader), isFoundByAI: reader.readBool())
        }
        let reason = try reader.readUInt8()
        guard let block = InputBlockReason(rawValue: reason) else {
            throw .valueOutOfRange("unknown input block reason \(reason)")
        }
        return .blocked(block)
    }

    private static func encodeAskTarget(
        _ target: AskTarget,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        try writer.writeString(target.name, maxBytes: JobWireLimits.maxNameBytes)
        writer.writeUInt8(target.kind.rawValue)
        writer.writeUInt16(target.frame.x)
        writer.writeUInt16(target.frame.y)
        writer.writeUInt16(target.frame.width)
        writer.writeUInt16(target.frame.height)
        writer.writeBool(target.isInWebPage)
    }

    private static func decodeAskTarget(_ reader: inout BinaryReader) throws(ProtocolError) -> AskTarget {
        let name = try reader.readString(maxBytes: JobWireLimits.maxNameBytes)
        let raw = try reader.readUInt8()
        guard let kind = AskTargetKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown ask target kind \(raw)")
        }
        let frame = try PictureFrame(
            x: reader.readUInt16(),
            y: reader.readUInt16(),
            width: reader.readUInt16(),
            height: reader.readUInt16()
        )
        return try AskTarget(name: name, kind: kind, frame: frame, isInWebPage: reader.readBool())
    }
}
