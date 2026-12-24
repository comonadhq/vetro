import Foundation

private enum SearchOutcomeKind: UInt8 {
    case found = 1
    case inputBlocked = 2
    case noMenus = 3
    case accessNeeded = 4
    case notResponding = 5
}

private enum RunOutcomeKind: UInt8 {
    case pressed = 1
    case unconfirmed = 2
    case inputBlocked = 3
    case notReady = 4
    case appNotInFront = 5
    case commandNotFound = 6
    case commandOff = 7
    case accessNeeded = 8
    case notResponding = 9
}

extension ControlMessage {
    func encodeMenuMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .searchMenuCommands(requestID, text):
            writer.writeUInt8(Tag.searchMenuCommands.rawValue)
            writer.writeUUID(requestID)
            try writer.writeString(text.value, maxBytes: MenuWireLimits.maxSearchBytes)
        case let .menuSearchAnswer(requestID, outcome):
            writer.writeUInt8(Tag.menuSearchAnswer.rawValue)
            writer.writeUUID(requestID)
            try Self.encodeSearchOutcome(outcome, into: &writer)
        case let .runMenuCommand(requestID, surfaceRevision, command):
            writer.writeUInt8(Tag.runMenuCommand.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt64(surfaceRevision)
            try writer.writeString(command.app.value, maxBytes: FrontmostAppBundleID.maxBytes)
            try Self.encodeMenuPath(command.path, into: &writer)
        case let .menuRunResult(requestID, outcome):
            writer.writeUInt8(Tag.menuRunResult.rawValue)
            writer.writeUUID(requestID)
            Self.encodeRunOutcome(outcome, into: &writer)
        default:
            return false
        }
        return true
    }

    static func decodeMenuBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .searchMenuCommands:
            return try .searchMenuCommands(
                requestID: reader.readUUID(),
                text: MenuSearchText(reader.readString(maxBytes: MenuWireLimits.maxSearchBytes))
            )
        case .menuSearchAnswer:
            return try .menuSearchAnswer(requestID: reader.readUUID(), decodeSearchOutcome(&reader))
        case .runMenuCommand:
            let requestID = try reader.readUUID()
            let surfaceRevision = try reader.readUInt64()
            let app = try FrontmostAppBundleID(reader.readString(maxBytes: FrontmostAppBundleID.maxBytes))
            let command = try MenuCommandName(app: app, path: decodeMenuPath(&reader))
            return .runMenuCommand(requestID: requestID, surfaceRevision: surfaceRevision, command)
        case .menuRunResult:
            return try .menuRunResult(requestID: reader.readUUID(), decodeRunOutcome(&reader))
        default:
            return nil
        }
    }

    private static func encodeSearchOutcome(
        _ outcome: MenuSearchOutcome,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch outcome {
        case let .found(matches):
            writer.writeUInt8(SearchOutcomeKind.found.rawValue)
            try encodeMenuApp(matches.app, into: &writer)
            writer.writeBool(matches.hasMore)
            writer.writeUInt8(UInt8(matches.rows.count))
            for row in matches.rows {
                try encodeMenuPath(row.command.path, into: &writer)
                writer.writeBool(row.isAvailable)
                writer.writeBool(row.shortcut != nil)
                if let shortcut = row.shortcut {
                    writer.writeUInt8(shortcut.modifiers.rawValue)
                    try writer.writeString(shortcut.key, maxBytes: MenuWireLimits.maxShortcutKeyBytes)
                }
            }
        case let .inputBlocked(reason):
            writer.writeUInt8(SearchOutcomeKind.inputBlocked.rawValue)
            writer.writeUInt8(reason.rawValue)
        case .noMenus:
            writer.writeUInt8(SearchOutcomeKind.noMenus.rawValue)
        case let .accessNeeded(app):
            writer.writeUInt8(SearchOutcomeKind.accessNeeded.rawValue)
            try encodeMenuApp(app, into: &writer)
        case let .notResponding(app):
            writer.writeUInt8(SearchOutcomeKind.notResponding.rawValue)
            try encodeMenuApp(app, into: &writer)
        }
    }

    private static func decodeSearchOutcome(_ reader: inout BinaryReader) throws(ProtocolError) -> MenuSearchOutcome {
        let raw = try reader.readUInt8()
        guard let kind = SearchOutcomeKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown menu search outcome \(raw)")
        }
        switch kind {
        case .found:
            return try .found(decodeMenuMatches(&reader))
        case .inputBlocked:
            return try .inputBlocked(decodeBlockReason(&reader))
        case .noMenus:
            return .noMenus
        case .accessNeeded:
            return try .accessNeeded(decodeMenuApp(&reader))
        case .notResponding:
            return try .notResponding(decodeMenuApp(&reader))
        }
    }

    private static func decodeMenuMatches(_ reader: inout BinaryReader) throws(ProtocolError) -> MenuMatches {
        let app = try decodeMenuApp(&reader)
        let hasMore = try reader.readBool()
        let count = try Int(reader.readUInt8())
        guard count <= MenuWireLimits.maxMatches else {
            throw .valueOutOfRange("too many menu matches")
        }
        var rows: [MenuCommandMatch] = []
        for _ in 0 ..< count {
            let command = try MenuCommandName(app: app.bundleID, path: decodeMenuPath(&reader))
            let isAvailable = try reader.readBool()
            let shortcut = try reader.readBool() ? decodeShortcut(&reader) : nil
            rows.append(MenuCommandMatch(command: command, isAvailable: isAvailable, shortcut: shortcut))
        }
        return try MenuMatches(app: app, rows: rows, hasMore: hasMore)
    }

    private static func decodeShortcut(_ reader: inout BinaryReader) throws(ProtocolError) -> MenuShortcut {
        try MenuShortcut(
            modifiers: KeyModifiers(rawValue: reader.readUInt8()),
            key: reader.readString(maxBytes: MenuWireLimits.maxShortcutKeyBytes)
        )
    }

    private static func encodeRunOutcome(_ outcome: MenuRunOutcome, into writer: inout BinaryWriter) {
        let kind: RunOutcomeKind = switch outcome {
        case .pressed: .pressed
        case .unconfirmed: .unconfirmed
        case .inputBlocked: .inputBlocked
        case .notReady: .notReady
        case .appNotInFront: .appNotInFront
        case .commandNotFound: .commandNotFound
        case .commandOff: .commandOff
        case .accessNeeded: .accessNeeded
        case .notResponding: .notResponding
        }
        writer.writeUInt8(kind.rawValue)
        if case let .inputBlocked(reason) = outcome {
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeRunOutcome(_ reader: inout BinaryReader) throws(ProtocolError) -> MenuRunOutcome {
        let raw = try reader.readUInt8()
        guard let kind = RunOutcomeKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown menu run outcome \(raw)")
        }
        return switch kind {
        case .pressed: .pressed
        case .unconfirmed: .unconfirmed
        case .inputBlocked: try .inputBlocked(decodeBlockReason(&reader))
        case .notReady: .notReady
        case .appNotInFront: .appNotInFront
        case .commandNotFound: .commandNotFound
        case .commandOff: .commandOff
        case .accessNeeded: .accessNeeded
        case .notResponding: .notResponding
        }
    }

    private static func decodeBlockReason(_ reader: inout BinaryReader) throws(ProtocolError) -> InputBlockReason {
        let raw = try reader.readUInt8()
        guard let reason = InputBlockReason(rawValue: raw) else {
            throw .valueOutOfRange("unknown input block reason \(raw)")
        }
        return reason
    }

    private static func encodeMenuApp(_ app: MenuApp, into writer: inout BinaryWriter) throws(ProtocolError) {
        try writer.writeString(app.bundleID.value, maxBytes: FrontmostAppBundleID.maxBytes)
        try writer.writeString(app.name, maxBytes: MenuWireLimits.maxTitleBytes)
    }

    private static func decodeMenuApp(_ reader: inout BinaryReader) throws(ProtocolError) -> MenuApp {
        try MenuApp(
            bundleID: FrontmostAppBundleID(reader.readString(maxBytes: FrontmostAppBundleID.maxBytes)),
            name: reader.readString(maxBytes: MenuWireLimits.maxTitleBytes)
        )
    }

    private static func encodeMenuPath(_ path: [String], into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(UInt8(path.count))
        for title in path {
            try writer.writeString(title, maxBytes: MenuWireLimits.maxTitleBytes)
        }
    }

    private static func decodeMenuPath(_ reader: inout BinaryReader) throws(ProtocolError) -> [String] {
        let count = try Int(reader.readUInt8())
        guard MenuWireLimits.pathDepth.contains(count) else {
            throw .valueOutOfRange("menu path depth out of range")
        }
        var path: [String] = []
        for _ in 0 ..< count {
            try path.append(reader.readString(maxBytes: MenuWireLimits.maxTitleBytes))
        }
        return path
    }
}
