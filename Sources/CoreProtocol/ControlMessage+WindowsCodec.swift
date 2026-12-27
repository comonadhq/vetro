import Foundation

private enum WindowsMessageKind: UInt8 {
    case list = 1
    case listed = 2
    case arrange = 3
    case arranged = 4
    case icons = 5
    case icon = 6
}

private enum LayoutKind: UInt8 {
    case none = 0
    case one = 1
    case two = 2
}

private enum ArrangementKind: UInt8 {
    case one = 1
    case two = 2
    case bringHere = 3
}

private enum OutcomeKind: UInt8 {
    case done = 0
    case refused = 1
    case displayGone = 2
    case blocked = 3
}

extension ControlMessage {
    static func encodeWindows(_ message: WindowsMessage, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.windows.rawValue)
        switch message {
        case let .list(requestID):
            writer.writeUInt8(WindowsMessageKind.list.rawValue)
            writer.writeUUID(requestID)
        case let .listed(requestID, answer):
            writer.writeUInt8(WindowsMessageKind.listed.rawValue)
            writer.writeUUID(requestID)
            try encodeBoardAnswer(answer, into: &writer)
        case let .arrange(requestID, displayID, arrangement):
            writer.writeUInt8(WindowsMessageKind.arrange.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt32(displayID)
            encodeArrangement(arrangement, into: &writer)
        case let .arranged(requestID, outcome):
            writer.writeUInt8(WindowsMessageKind.arranged.rawValue)
            writer.writeUUID(requestID)
            encodeOutcome(outcome, into: &writer)
        case let .icons(requestID, request):
            writer.writeUInt8(WindowsMessageKind.icons.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(UInt8(request.windows.count))
            for window in request.windows { encodeWindowIdentity(window, into: &writer) }
        case let .icon(requestID, icon):
            writer.writeUInt8(WindowsMessageKind.icon.rawValue)
            writer.writeUUID(requestID)
            encodeWindowIdentity(icon.window, into: &writer)
            try writer.writeLengthPrefixedBytes(icon.png, maxBytes: WindowIcon.maxBytes)
        }
    }

    static func decodeWindows(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowsMessage {
        let kind = try decodeKind(WindowsMessageKind.self, "windows message", from: &reader)
        let requestID = try reader.readUUID()
        switch kind {
        case .list:
            return .list(requestID: requestID)
        case .listed:
            return try .listed(requestID: requestID, decodeBoardAnswer(&reader))
        case .arrange:
            return try .arrange(requestID: requestID, displayID: reader.readUInt32(), decodeArrangement(&reader))
        case .arranged:
            return try .arranged(requestID: requestID, decodeOutcome(&reader))
        case .icons:
            return try .icons(requestID: requestID, decodeIconRequest(&reader))
        case .icon:
            let icon = try WindowIcon(
                window: decodeWindowIdentity(&reader),
                png: reader.readLengthPrefixedBytes(maxBytes: WindowIcon.maxBytes)
            )
            return .icon(requestID: requestID, icon)
        }
    }

    static func encodeWindow(_ window: WindowDescriptor, into writer: inout BinaryWriter) throws(ProtocolError) {
        encodeWindowIdentity(window.identity, into: &writer)
        try writer.writeString(window.title, maxBytes: WindowDescriptor.maxTitleBytes)
        try writer.writeString(window.applicationName, maxBytes: WindowDescriptor.maxApplicationNameBytes)
        writer.writeBool(window.bundleID != nil)
        if let bundleID = window.bundleID {
            try writer.writeString(bundleID, maxBytes: WindowDescriptor.maxBundleIDBytes)
        }
        writer.writeUInt8(window.availability.rawValue)
    }

    static func decodeWindow(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowDescriptor {
        try WindowDescriptor(
            identity: decodeWindowIdentity(&reader),
            title: reader.readString(maxBytes: WindowDescriptor.maxTitleBytes),
            applicationName: reader.readString(maxBytes: WindowDescriptor.maxApplicationNameBytes),
            bundleID: reader.readBool() ? reader.readString(maxBytes: WindowDescriptor.maxBundleIDBytes) : nil,
            availability: decodeKind(WindowAvailability.self, "window availability", from: &reader)
        )
    }

    private static func encodeBoardAnswer(
        _ answer: WindowBoardAnswer,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch answer {
        case let .blocked(reason):
            writer.writeUInt8(reason.rawValue)
        case let .board(board):
            writer.writeUInt8(noInputBlock)
            writer.writeUInt64(board.revision)
            encodeLayout(board.layout, into: &writer)
            writer.writeUInt8(UInt8(board.windows.count))
            for entry in board.windows {
                try encodeWindow(entry.window, into: &writer)
                writer.writeUInt32(entry.displayID)
            }
        }
    }

    private static func decodeBoardAnswer(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> WindowBoardAnswer {
        if let reason = try decodeInputBlockReason(&reader) {
            return .blocked(reason)
        }
        let revision = try reader.readUInt64()
        let layout = try decodeLayout(&reader)
        var windows: [BoardWindow] = []
        for _ in try 0 ..< reader.readUInt8() {
            guard windows.count < WindowBoardLimits.maxWindows else {
                throw .valueOutOfRange("window board exceeds \(WindowBoardLimits.maxWindows) windows")
            }
            try windows.append(BoardWindow(window: decodeWindow(&reader), displayID: reader.readUInt32()))
        }
        return try .board(WindowBoard(revision: revision, layout: layout, windows: windows))
    }

    private static func encodeLayout(_ layout: WindowLayout, into writer: inout BinaryWriter) {
        switch layout {
        case .none:
            writer.writeUInt8(LayoutKind.none.rawValue)
        case let .one(window):
            writer.writeUInt8(LayoutKind.one.rawValue)
            writer.writeUInt32(window)
        case let .two(first, second):
            writer.writeUInt8(LayoutKind.two.rawValue)
            writer.writeUInt32(first)
            writer.writeUInt32(second)
        }
    }

    private static func decodeLayout(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowLayout {
        switch try decodeKind(LayoutKind.self, "window layout", from: &reader) {
        case .none: .none
        case .one: try .one(reader.readUInt32())
        case .two: try .two(reader.readUInt32(), reader.readUInt32())
        }
    }

    private static func encodeArrangement(_ arrangement: WindowArrangement, into writer: inout BinaryWriter) {
        let kind: ArrangementKind = switch arrangement {
        case .one: .one
        case .two: .two
        case .bringHere: .bringHere
        }
        writer.writeUInt8(kind.rawValue)
        for window in arrangement.windows {
            encodeWindowIdentity(window, into: &writer)
        }
    }

    private static func decodeArrangement(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> WindowArrangement {
        switch try decodeKind(ArrangementKind.self, "window arrangement", from: &reader) {
        case .one:
            return try .one(decodeWindowIdentity(&reader))
        case .bringHere:
            return try .bringHere(decodeWindowIdentity(&reader))
        case .two:
            let first = try decodeWindowIdentity(&reader)
            let second = try decodeWindowIdentity(&reader)
            guard first.windowID != second.windowID else {
                throw .valueOutOfRange("two windows must be different")
            }
            return .two(first, second)
        }
    }

    private static func encodeOutcome(_ outcome: WindowArrangeOutcome, into writer: inout BinaryWriter) {
        switch outcome {
        case .done:
            writer.writeUInt8(OutcomeKind.done.rawValue)
        case let .refused(refusal, windowID):
            writer.writeUInt8(OutcomeKind.refused.rawValue)
            writer.writeUInt8(refusal.rawValue)
            writer.writeUInt32(windowID)
        case .displayGone:
            writer.writeUInt8(OutcomeKind.displayGone.rawValue)
        case let .blocked(reason):
            writer.writeUInt8(OutcomeKind.blocked.rawValue)
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeOutcome(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowArrangeOutcome {
        switch try decodeKind(OutcomeKind.self, "window outcome", from: &reader) {
        case .done:
            return .done
        case .refused:
            let refusal = try decodeKind(WindowRefusal.self, "window refusal", from: &reader)
            return try .refused(refusal, windowID: reader.readUInt32())
        case .displayGone:
            return .displayGone
        case .blocked:
            return try .blocked(decodeKind(InputBlockReason.self, "input block reason", from: &reader))
        }
    }

    private static func decodeKind<Kind: RawRepresentable<UInt8>>(
        _: Kind.Type,
        _ name: String,
        from reader: inout BinaryReader
    ) throws(ProtocolError) -> Kind {
        let raw = try reader.readUInt8()
        guard let kind = Kind(rawValue: raw) else {
            throw .valueOutOfRange("unknown \(name) \(raw)")
        }
        return kind
    }
}
