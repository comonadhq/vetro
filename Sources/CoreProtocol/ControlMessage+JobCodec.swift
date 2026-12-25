import Foundation

private enum JobRequestKind: UInt8 {
    case follow = 1
    case stop = 2
    case press = 3
    case open = 4
}

private enum JobPhaseKind: UInt8 {
    case notShown = 1
    case working = 2
    case percent = 3
    case asksWithButtons = 4
    case asksToOpen = 5
    case ended = 6
}

private enum JobAnswerResultKind: UInt8 {
    case done = 1
    case unconfirmed = 2
    case dialogChanged = 3
    case buttonOff = 4
    case inputBlocked = 5
    case notReady = 6
    case failed = 7
}

extension ControlMessage {
    func encodeJobMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .jobRequest(request):
            writer.writeUInt8(Tag.jobRequest.rawValue)
            Self.encodeJobRequest(request, into: &writer)
        case let .jobState(state):
            writer.writeUInt8(Tag.jobState.rawValue)
            writer.writeUUID(state.id)
            try writer.writeString(state.app, maxBytes: JobWireLimits.maxNameBytes)
            try writer.writeString(state.title, maxBytes: JobWireLimits.maxNameBytes)
            try Self.encodeJobPhase(state.phase, into: &writer)
        case let .jobAnswerResult(dialogID, result):
            writer.writeUInt8(Tag.jobAnswerResult.rawValue)
            writer.writeUUID(dialogID)
            Self.encodeJobAnswerResult(result, into: &writer)
        case let .jobSign(dialogID, number):
            writer.writeUInt8(Tag.jobSign.rawValue)
            writer.writeUUID(dialogID)
            writer.writeUInt64(number)
        default:
            return try encodeAskMessage(&writer)
        }
        return true
    }

    static func decodeJobBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .jobRequest:
            try .jobRequest(decodeJobRequest(&reader))
        case .jobState:
            try .jobState(JobState(
                id: reader.readUUID(),
                app: reader.readString(maxBytes: JobWireLimits.maxNameBytes),
                title: reader.readString(maxBytes: JobWireLimits.maxNameBytes),
                phase: decodeJobPhase(&reader)
            ))
        case .jobAnswerResult:
            try .jobAnswerResult(dialogID: reader.readUUID(), decodeJobAnswerResult(&reader))
        case .jobSign:
            try .jobSign(dialogID: reader.readUUID(), number: reader.readUInt64())
        default:
            try decodeAskBody(tag: tag, reader: &reader)
        }
    }

    private static func encodeJobRequest(_ request: JobRequest, into writer: inout BinaryWriter) {
        switch request {
        case let .follow(id):
            writer.writeUInt8(JobRequestKind.follow.rawValue)
            writer.writeUUID(id)
        case let .stop(id):
            writer.writeUInt8(JobRequestKind.stop.rawValue)
            writer.writeUUID(id)
        case let .answer(answer):
            let kind: JobRequestKind = answer.action == .open ? .open : .press
            writer.writeUInt8(kind.rawValue)
            writer.writeUUID(answer.jobID)
            writer.writeUUID(answer.dialogID)
            writer.writeUInt64(answer.surfaceRevision)
            writer.writeUInt64(answer.sign)
            if case let .press(button) = answer.action {
                writer.writeUInt8(button)
            }
        }
    }

    private static func decodeJobRequest(_ reader: inout BinaryReader) throws(ProtocolError) -> JobRequest {
        let raw = try reader.readUInt8()
        guard let kind = JobRequestKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown job request \(raw)")
        }
        let id = try reader.readUUID()
        switch kind {
        case .follow:
            return .follow(id: id)
        case .stop:
            return .stop(id: id)
        case .press, .open:
            return try .answer(JobAnswer(
                jobID: id,
                dialogID: reader.readUUID(),
                surfaceRevision: reader.readUInt64(),
                sign: reader.readUInt64(),
                action: kind == .open ? .open : .press(button: reader.readUInt8())
            ))
        }
    }

    private static func encodeJobPhase(
        _ phase: JobPhase,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch phase {
        case .running(.notShown):
            writer.writeUInt8(JobPhaseKind.notShown.rawValue)
        case .running(.working):
            writer.writeUInt8(JobPhaseKind.working.rawValue)
        case let .running(.percent(percent)):
            writer.writeUInt8(JobPhaseKind.percent.rawValue)
            writer.writeUInt8(percent)
        case let .asks(dialog):
            try encodeJobDialog(dialog, into: &writer)
        case let .ended(end):
            writer.writeUInt8(JobPhaseKind.ended.rawValue)
            writer.writeUInt8(end.rawValue)
        }
    }

    private static func encodeJobDialog(
        _ dialog: JobDialog,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        let kind: JobPhaseKind = if case .buttons = dialog.choices { .asksWithButtons } else { .asksToOpen }
        writer.writeUInt8(kind.rawValue)
        writer.writeUUID(dialog.id)
        try writer.writeString(dialog.title, maxBytes: JobWireLimits.maxNameBytes)
        try writer.writeString(dialog.message, maxBytes: JobWireLimits.maxMessageBytes)
        switch dialog.choices {
        case let .buttons(buttons):
            writer.writeUInt8(UInt8(buttons.count))
            for button in buttons {
                try writer.writeString(button.title, maxBytes: JobWireLimits.maxNameBytes)
                writer.writeBool(button.isEnabled)
            }
        case let .openOnly(reason):
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeJobPhase(_ reader: inout BinaryReader) throws(ProtocolError) -> JobPhase {
        let raw = try reader.readUInt8()
        guard let kind = JobPhaseKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown job phase \(raw)")
        }
        switch kind {
        case .notShown:
            return .running(.notShown)
        case .working:
            return .running(.working)
        case .percent:
            return try .running(.percent(reader.readUInt8()))
        case .asksWithButtons, .asksToOpen:
            return try .asks(JobDialog(
                id: reader.readUUID(),
                title: reader.readString(maxBytes: JobWireLimits.maxNameBytes),
                message: reader.readString(maxBytes: JobWireLimits.maxMessageBytes),
                choices: kind == .asksToOpen ? .openOnly(decodeOpenReason(&reader)) : .buttons(decodeButtons(&reader))
            ))
        case .ended:
            let end = try reader.readUInt8()
            guard let end = JobEnd(rawValue: end) else {
                throw .valueOutOfRange("unknown job end \(end)")
            }
            return .ended(end)
        }
    }

    private static func decodeOpenReason(_ reader: inout BinaryReader) throws(ProtocolError) -> DialogOpenReason {
        let raw = try reader.readUInt8()
        guard let reason = DialogOpenReason(rawValue: raw) else {
            throw .valueOutOfRange("unknown dialog reason \(raw)")
        }
        return reason
    }

    private static func decodeButtons(_ reader: inout BinaryReader) throws(ProtocolError) -> [DialogButton] {
        let count = try Int(reader.readUInt8())
        guard JobWireLimits.buttonCount.contains(count) else {
            throw .valueOutOfRange("dialog button count out of range")
        }
        var buttons: [DialogButton] = []
        for _ in 0 ..< count {
            try buttons.append(DialogButton(
                title: reader.readString(maxBytes: JobWireLimits.maxNameBytes),
                isEnabled: reader.readBool()
            ))
        }
        return buttons
    }

    private static func encodeJobAnswerResult(_ result: JobAnswerResult, into writer: inout BinaryWriter) {
        let kind: JobAnswerResultKind = switch result {
        case .done: .done
        case .unconfirmed: .unconfirmed
        case .dialogChanged: .dialogChanged
        case .buttonOff: .buttonOff
        case .inputBlocked: .inputBlocked
        case .notReady: .notReady
        case .failed: .failed
        }
        writer.writeUInt8(kind.rawValue)
        if case let .inputBlocked(reason) = result {
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeJobAnswerResult(_ reader: inout BinaryReader) throws(ProtocolError) -> JobAnswerResult {
        let raw = try reader.readUInt8()
        guard let kind = JobAnswerResultKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown job answer result \(raw)")
        }
        switch kind {
        case .done: return .done
        case .unconfirmed: return .unconfirmed
        case .dialogChanged: return .dialogChanged
        case .buttonOff: return .buttonOff
        case .notReady: return .notReady
        case .failed: return .failed
        case .inputBlocked:
            let raw = try reader.readUInt8()
            guard let reason = InputBlockReason(rawValue: raw) else {
                throw .valueOutOfRange("unknown input block reason \(raw)")
            }
            return .inputBlocked(reason)
        }
    }
}
