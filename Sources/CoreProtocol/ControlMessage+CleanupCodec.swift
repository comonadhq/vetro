import Foundation

private enum CleanupMessageKind: UInt8 {
    case scan = 1
    case scanEvent = 2
    case clean = 3
    case progress = 4
    case result = 5
    case stop = 6
    case cancel = 7
    case refused = 8
}

private enum ScanEventKind: UInt8 {
    case measuring = 1
    case group = 2
    case ready = 3
}

extension ControlMessage {
    static func encodeCleanup(_ message: CleanupMessage, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.cleanup.rawValue)
        switch message {
        case let .scan(requestID):
            writer.writeUInt8(CleanupMessageKind.scan.rawValue)
            writer.writeUUID(requestID)
        case let .scanEvent(requestID, event):
            writer.writeUInt8(CleanupMessageKind.scanEvent.rawValue)
            writer.writeUUID(requestID)
            try encodeScanEvent(event, into: &writer)
        case let .clean(requestID, previewID, selection):
            writer.writeUInt8(CleanupMessageKind.clean.rawValue)
            writer.writeUUID(requestID)
            writer.writeUUID(previewID)
            encodeSelection(selection, into: &writer)
        case let .progress(requestID, progress):
            writer.writeUInt8(CleanupMessageKind.progress.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(progress.kind.rawValue)
            writer.writeUInt32(progress.doneItems)
            writer.writeUInt32(progress.totalItems)
            writer.writeUInt64(progress.removedBytes)
        case let .result(requestID, result):
            writer.writeUInt8(CleanupMessageKind.result.rawValue)
            writer.writeUUID(requestID)
            try encodeCleanupResult(result, into: &writer)
        case let .stop(requestID):
            writer.writeUInt8(CleanupMessageKind.stop.rawValue)
            writer.writeUUID(requestID)
        case let .cancel(requestID):
            writer.writeUInt8(CleanupMessageKind.cancel.rawValue)
            writer.writeUUID(requestID)
        case let .refused(requestID, status):
            writer.writeUInt8(CleanupMessageKind.refused.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(status.rawValue)
        }
    }

    static func decodeCleanup(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupMessage {
        let raw = try reader.readUInt8()
        guard let kind = CleanupMessageKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown cleanup message \(raw)")
        }
        let requestID = try reader.readUUID()
        switch kind {
        case .scan:
            return .scan(requestID: requestID)
        case .scanEvent:
            return try .scanEvent(requestID: requestID, decodeScanEvent(&reader))
        case .clean:
            let previewID = try reader.readUUID()
            return try .clean(requestID: requestID, previewID: previewID, decodeSelection(&reader))
        case .progress:
            return try .progress(requestID: requestID, CleanupProgress(
                kind: decodeGroupKind(&reader),
                doneItems: reader.readUInt32(),
                totalItems: reader.readUInt32(),
                removedBytes: reader.readUInt64()
            ))
        case .result:
            return try .result(requestID: requestID, decodeCleanupResult(&reader))
        case .stop:
            return .stop(requestID: requestID)
        case .cancel:
            return .cancel(requestID: requestID)
        case .refused:
            return try .refused(requestID: requestID, decodeCareStatus(&reader))
        }
    }
}

private extension ControlMessage {
    static func encodeScanEvent(_ event: CleanupScanEvent, into writer: inout BinaryWriter) throws(ProtocolError) {
        switch event {
        case let .measuring(kind, foundBytes):
            writer.writeUInt8(ScanEventKind.measuring.rawValue)
            writer.writeUInt8(kind.rawValue)
            writer.writeUInt64(foundBytes)
        case let .group(group):
            writer.writeUInt8(ScanEventKind.group.rawValue)
            writer.writeUInt8(group.kind.rawValue)
            switch group.content {
            case .needsFullDiskAccess:
                writer.writeBool(false)
            case let .found(findings):
                writer.writeBool(true)
                try encodeFindings(findings, into: &writer)
            }
        case let .ready(previewID, disk):
            writer.writeUInt8(ScanEventKind.ready.rawValue)
            writer.writeUUID(previewID)
            encodeDisk(disk, into: &writer)
        }
    }

    static func decodeScanEvent(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupScanEvent {
        let raw = try reader.readUInt8()
        guard let event = ScanEventKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown cleanup scan event \(raw)")
        }
        switch event {
        case .measuring:
            return try .measuring(decodeGroupKind(&reader), foundBytes: reader.readUInt64())
        case .group:
            let kind = try decodeGroupKind(&reader)
            let content: CleanupGroupContent = try reader.readBool()
                ? .found(decodeFindings(&reader))
                : .needsFullDiskAccess
            return .group(CleanupGroup(kind: kind, content: content))
        case .ready:
            return try .ready(previewID: reader.readUUID(), disk: decodeDisk(&reader))
        }
    }

    static func encodeFindings(_ findings: CleanupFindings, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt16(UInt16(findings.items.count))
        for item in findings.items {
            try writer.writeString(item.path, maxBytes: CareWireLimits.maxPathBytes)
            writer.writeBool(item.label != nil)
            if let label = item.label {
                try writer.writeString(label, maxBytes: CleanupWireLimits.maxLabelBytes)
            }
            writer.writeUInt64(item.sizeBytes)
            writer.writeBool(item.isSizePartial)
            writer.writeUInt64(item.changedAtSeconds)
            writer.writeUInt64(item.fingerprint)
        }
        writer.writeUInt32(findings.unlistedCount)
        writer.writeUInt64(findings.unlistedBytes)
        try encodeSkippedEntries(findings.skipped, into: &writer)
        writer.writeUInt32(findings.unlistedSkippedCount)
        writer.writeBool(findings.didStopEarly)
    }

    static func decodeFindings(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupFindings {
        let count = try Int(reader.readUInt16())
        guard count <= CleanupWireLimits.maxItemsPerGroup else {
            throw .valueOutOfRange("too many cleanup items")
        }
        var items: [CleanupItem] = []
        for _ in 0 ..< count {
            let path = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
            let label = try reader.readBool() ? reader.readString(maxBytes: CleanupWireLimits.maxLabelBytes) : nil
            try items.append(CleanupItem(
                path: path,
                label: label,
                sizeBytes: reader.readUInt64(),
                isSizePartial: reader.readBool(),
                changedAtSeconds: reader.readUInt64(),
                fingerprint: reader.readUInt64()
            ))
        }
        return try CleanupFindings(
            items: items,
            unlistedCount: reader.readUInt32(),
            unlistedBytes: reader.readUInt64(),
            skipped: decodeSkippedEntries(&reader),
            unlistedSkippedCount: reader.readUInt32(),
            didStopEarly: reader.readBool()
        )
    }

    static func encodeSelection(_ selection: CleanupSelection, into writer: inout BinaryWriter) {
        writer.writeUInt8(UInt8(selection.choices.count))
        for choice in selection.choices {
            writer.writeUInt8(choice.kind.rawValue)
            writer.writeUInt16(UInt16(choice.itemIndexes.count))
            for index in choice.itemIndexes {
                writer.writeUInt16(index)
            }
        }
    }

    static func decodeSelection(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupSelection {
        let count = try Int(reader.readUInt8())
        guard count <= CleanupGroupKind.allCases.count else {
            throw .valueOutOfRange("too many cleanup choices")
        }
        var choices: [CleanupChoice] = []
        for _ in 0 ..< count {
            let kind = try decodeGroupKind(&reader)
            let indexCount = try Int(reader.readUInt16())
            guard indexCount <= CleanupWireLimits.maxItemsPerGroup else {
                throw .valueOutOfRange("too many cleanup indexes")
            }
            var indexes: [UInt16] = []
            for _ in 0 ..< indexCount {
                try indexes.append(reader.readUInt16())
            }
            try choices.append(CleanupChoice(kind: kind, itemIndexes: indexes))
        }
        return try CleanupSelection(choices)
    }

    static func encodeCleanupResult(_ result: CleanupResult, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUUID(result.previewID)
        writer.writeUInt8(result.end.rawValue)
        writer.writeUInt8(UInt8(result.groups.count))
        for group in result.groups {
            writer.writeUInt8(group.kind.rawValue)
            writer.writeUInt32(group.removedCount)
            writer.writeUInt64(group.removedBytes)
            try encodeSkippedEntries(group.kept, into: &writer)
            writer.writeUInt32(group.unlistedKeptCount)
        }
        encodeDisk(result.diskBefore, into: &writer)
        encodeDisk(result.diskAfter, into: &writer)
    }

    static func decodeCleanupResult(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupResult {
        let previewID = try reader.readUUID()
        let rawEnd = try reader.readUInt8()
        guard let end = CleanupEnd(rawValue: rawEnd) else {
            throw .valueOutOfRange("unknown cleanup end \(rawEnd)")
        }
        let count = try Int(reader.readUInt8())
        guard count <= CleanupGroupKind.allCases.count else {
            throw .valueOutOfRange("too many cleanup group results")
        }
        var groups: [CleanupGroupResult] = []
        for _ in 0 ..< count {
            try groups.append(CleanupGroupResult(
                kind: decodeGroupKind(&reader),
                removedCount: reader.readUInt32(),
                removedBytes: reader.readUInt64(),
                kept: decodeSkippedEntries(&reader),
                unlistedKeptCount: reader.readUInt32()
            ))
        }
        return try CleanupResult(
            previewID: previewID,
            end: end,
            groups: groups,
            diskBefore: decodeDisk(&reader),
            diskAfter: decodeDisk(&reader)
        )
    }

    static func encodeDisk(_ disk: CleanupDiskSpace, into writer: inout BinaryWriter) {
        writer.writeUInt64(disk.availableBytes)
        writer.writeUInt64(disk.totalBytes)
    }

    static func decodeDisk(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupDiskSpace {
        try CleanupDiskSpace(availableBytes: reader.readUInt64(), totalBytes: reader.readUInt64())
    }

    static func decodeGroupKind(_ reader: inout BinaryReader) throws(ProtocolError) -> CleanupGroupKind {
        let raw = try reader.readUInt8()
        guard let kind = CleanupGroupKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown cleanup group \(raw)")
        }
        return kind
    }
}
