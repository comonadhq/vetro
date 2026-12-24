import Foundation

extension ControlMessage {
    func encodeCareMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        let startCount = writer.data.count
        switch self {
        case let .listCareApps(requestID):
            writer.writeUInt8(Tag.listCareApps.rawValue)
            writer.writeUUID(requestID)
        case let .careAppList(appList):
            try Self.encodeCareAppList(appList, into: &writer)
        case let .requestCarePreview(requestID, target):
            try Self.encodeCarePreviewRequest(requestID: requestID, target: target, into: &writer)
        case let .carePreview(preview):
            try Self.encodeCarePreview(preview, into: &writer)
        case let .confirmCarePreview(requestID, previewID, kind):
            writer.writeUInt8(Tag.confirmCarePreview.rawValue)
            writer.writeUUID(requestID)
            writer.writeUUID(previewID)
            writer.writeUInt8(kind.rawValue)
        case let .cancelCarePreview(requestID, previewID, kind):
            writer.writeUInt8(Tag.cancelCarePreview.rawValue)
            writer.writeUUID(requestID)
            writer.writeUUID(previewID)
            writer.writeUInt8(kind.rawValue)
        case let .careActionResult(result):
            try Self.encodeCareActionResult(result, into: &writer)
        case let .cleanup(message):
            try Self.encodeCleanup(message, into: &writer)
        case let .openApps(message):
            try Self.encodeOpenApps(message, into: &writer)
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses:
            return false
        }
        let encodedBytes = writer.data.count - startCount
        guard encodedBytes <= CareWireLimits.maxPayloadBytes else {
            throw .valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")
        }
        return true
    }

    static func decodeCareBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .listCareApps:
            try ensureCarePayloadWithinLimit(reader)
            return try .listCareApps(requestID: reader.readUUID())
        case .careAppList:
            try ensureCarePayloadWithinLimit(reader)
            return try .careAppList(decodeCareAppList(&reader))
        case .requestCarePreview:
            try ensureCarePayloadWithinLimit(reader)
            return try decodeCarePreviewRequest(&reader)
        case .carePreview:
            try ensureCarePayloadWithinLimit(reader)
            return try .carePreview(decodeCarePreview(&reader))
        case .confirmCarePreview:
            try ensureCarePayloadWithinLimit(reader)
            return try .confirmCarePreview(
                requestID: reader.readUUID(),
                previewID: reader.readUUID(),
                kind: decodeCareOperationKind(&reader)
            )
        case .cancelCarePreview:
            try ensureCarePayloadWithinLimit(reader)
            return try .cancelCarePreview(
                requestID: reader.readUUID(),
                previewID: reader.readUUID(),
                kind: decodeCareOperationKind(&reader)
            )
        case .careActionResult:
            try ensureCarePayloadWithinLimit(reader)
            return try .careActionResult(decodeCareActionResult(&reader))
        case .cleanup:
            try ensureCarePayloadWithinLimit(reader)
            return try .cleanup(decodeCleanup(&reader))
        case .openApps:
            try ensureCarePayloadWithinLimit(reader)
            return try .openApps(decodeOpenApps(&reader))
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses:
            return nil
        }
    }

    private static func decodeCareOperationKind(_ reader: inout BinaryReader) throws(ProtocolError)
        -> CareOperationKind {
        let raw = try reader.readUInt8()
        guard let kind = CareOperationKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown care operation kind \(raw)")
        }
        return kind
    }

    private static func ensureCarePayloadWithinLimit(_ reader: BinaryReader) throws(ProtocolError) {
        guard 1 + reader.remainingCount <= CareWireLimits.maxPayloadBytes else {
            throw .valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")
        }
    }

    private static func encodeCarePreviewRequest(
        requestID: UUID,
        target: CarePreviewTarget,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUInt8(Tag.requestCarePreview.rawValue)
        writer.writeUUID(requestID)
        switch target {
        case .cleanup:
            writer.writeUInt8(1)
        case let .uninstall(bundlePath):
            try CareWireLimits.validateNonEmptyPath(bundlePath)
            writer.writeUInt8(2)
            try writer.writeString(bundlePath, maxBytes: CareWireLimits.maxPathBytes)
        }
    }

    private static func decodeCarePreviewRequest(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let requestID = try reader.readUUID()
        let kind = try reader.readUInt8()
        switch kind {
        case 1:
            return .requestCarePreview(requestID: requestID, target: .cleanup)
        case 2:
            let path = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
            try CareWireLimits.validateNonEmptyPath(path)
            return .requestCarePreview(requestID: requestID, target: .uninstall(bundlePath: path))
        default:
            throw .valueOutOfRange("unknown care preview target kind \(kind)")
        }
    }

    private static func encodeCareAppList(
        _ appList: CareAppList,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard appList.apps.count <= CareWireLimits.maxAppDescriptors else {
            throw .valueOutOfRange("app list count exceeds \(CareWireLimits.maxAppDescriptors)")
        }
        writer.writeUInt8(Tag.careAppList.rawValue)
        writer.writeUUID(appList.requestID)
        writer.writeUInt16(UInt16(appList.apps.count))
        for app in appList.apps {
            try writer.writeString(app.name, maxBytes: CareWireLimits.maxAppNameBytes)
            writer.writeBool(app.bundleID != nil)
            if let bundleID = app.bundleID {
                try writer.writeString(bundleID, maxBytes: CareWireLimits.maxBundleIDBytes)
            }
            try writer.writeString(app.bundlePath, maxBytes: CareWireLimits.maxPathBytes)
            writer.writeUInt64(app.sizeBytes)
            writer.writeBool(app.denialReason != nil)
            if let denialReason = app.denialReason {
                writer.writeUInt8(denialReason.rawValue)
            }
        }
        writer.writeUInt32(appList.omittedAppCount)
        writer.writeBool(appList.didHitTimeLimit)
    }

    private static func decodeCareAppList(_ reader: inout BinaryReader) throws(ProtocolError) -> CareAppList {
        let requestID = try reader.readUUID()
        let count = try Int(reader.readUInt16())
        guard count <= CareWireLimits.maxAppDescriptors else {
            throw .valueOutOfRange("app list count exceeds \(CareWireLimits.maxAppDescriptors)")
        }
        var apps: [InstalledAppDescriptor] = []
        apps.reserveCapacity(min(count, 64))
        for _ in 0 ..< count {
            let name = try reader.readString(maxBytes: CareWireLimits.maxAppNameBytes)
            let bundleID = try reader.readBool()
                ? reader.readString(maxBytes: CareWireLimits.maxBundleIDBytes)
                : nil
            let bundlePath = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
            let sizeBytes = try reader.readUInt64()
            let denialReason = try decodeOptionalDenialReason(&reader)
            try apps.append(InstalledAppDescriptor(
                name: name,
                bundleID: bundleID,
                bundlePath: bundlePath,
                sizeBytes: sizeBytes,
                denialReason: denialReason
            ))
        }
        let omittedAppCount = try reader.readUInt32()
        let didHitTimeLimit = try reader.readBool()
        return try CareAppList(
            requestID: requestID,
            apps: apps,
            omittedAppCount: omittedAppCount,
            didHitTimeLimit: didHitTimeLimit
        )
    }

    private static func encodeCarePreview(
        _ preview: CarePreviewPayload,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUInt8(Tag.carePreview.rawValue)
        switch preview {
        case let .cleanup(payload):
            writer.writeUInt8(1)
            try encodeCleanupPreview(payload, into: &writer)
        case let .uninstall(payload):
            writer.writeUInt8(2)
            try encodeUninstallPreview(payload, into: &writer)
        }
    }

    private static func decodeCarePreview(_ reader: inout BinaryReader) throws(ProtocolError) -> CarePreviewPayload {
        let kind = try reader.readUInt8()
        switch kind {
        case 1:
            return try .cleanup(decodeCleanupPreview(&reader))
        case 2:
            return try .uninstall(decodeUninstallPreview(&reader))
        default:
            throw .valueOutOfRange("unknown care preview kind \(kind)")
        }
    }

    private static func encodeCleanupPreview(
        _ payload: CleanupPreviewPayload,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUUID(payload.requestID)
        writer.writeUUID(payload.previewID)
        writer.writeUInt16(UInt16(payload.entries.count))
        for entry in payload.entries {
            try writer.writeString(entry.path, maxBytes: CareWireLimits.maxPathBytes)
            writer.writeUInt64(entry.sizeBytes)
            writer.writeUInt8(entry.category.rawValue)
        }
        try encodeSkippedEntries(payload.skippedEntries, into: &writer)
        writer.writeUInt64(payload.totalBytes)
        writer.writeUInt32(payload.omittedEntryCount)
        writer.writeUInt32(payload.omittedSkippedCount)
        writer.writeBool(payload.didHitTimeLimit)
    }

    private static func decodeCleanupPreview(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> CleanupPreviewPayload {
        let requestID = try reader.readUUID()
        let previewID = try reader.readUUID()
        let entryCount = try Int(reader.readUInt16())
        guard entryCount <= CareWireLimits.maxPreviewEntries else {
            throw .valueOutOfRange("cleanup preview entry count exceeds \(CareWireLimits.maxPreviewEntries)")
        }
        var entries: [CleanupPreviewEntry] = []
        entries.reserveCapacity(min(entryCount, 64))
        for _ in 0 ..< entryCount {
            let path = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
            let sizeBytes = try reader.readUInt64()
            let rawCategory = try reader.readUInt8()
            guard let category = CareCleanupCategory(rawValue: rawCategory) else {
                throw .valueOutOfRange("unknown cleanup category \(rawCategory)")
            }
            try entries.append(CleanupPreviewEntry(path: path, sizeBytes: sizeBytes, category: category))
        }
        let skippedEntries = try decodeSkippedEntries(&reader)
        let totalBytes = try reader.readUInt64()
        let omittedEntryCount = try reader.readUInt32()
        let omittedSkippedCount = try reader.readUInt32()
        let didHitTimeLimit = try reader.readBool()
        return try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: entries,
            skippedEntries: skippedEntries,
            totalBytes: totalBytes,
            omittedEntryCount: omittedEntryCount,
            omittedSkippedCount: omittedSkippedCount,
            didHitTimeLimit: didHitTimeLimit
        )
    }

    private static func encodeUninstallPreview(
        _ payload: UninstallPreviewPayload,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUUID(payload.requestID)
        writer.writeUUID(payload.previewID)
        try writer.writeString(payload.appName, maxBytes: CareWireLimits.maxAppNameBytes)
        writer.writeBool(payload.bundleID != nil)
        if let bundleID = payload.bundleID {
            try writer.writeString(bundleID, maxBytes: CareWireLimits.maxBundleIDBytes)
        }
        try writer.writeString(payload.bundlePath, maxBytes: CareWireLimits.maxPathBytes)
        writer.writeUInt64(payload.bundleSizeBytes)
        writer.writeUInt8(payload.partialSizeReason?.rawValue ?? 0)
        writer.writeUInt8(UInt8(payload.preservedData.count))
        for kind in payload.preservedData {
            writer.writeUInt8(kind.rawValue)
        }
    }

    private static func decodeUninstallPreview(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> UninstallPreviewPayload {
        let requestID = try reader.readUUID()
        let previewID = try reader.readUUID()
        let appName = try reader.readString(maxBytes: CareWireLimits.maxAppNameBytes)
        let bundleID = try reader.readBool()
            ? reader.readString(maxBytes: CareWireLimits.maxBundleIDBytes)
            : nil
        let bundlePath = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
        let bundleSizeBytes = try reader.readUInt64()
        let rawPartialReason = try reader.readUInt8()
        let partialSizeReason: CarePartialSizeReason?
        if rawPartialReason == 0 {
            partialSizeReason = nil
        } else if let reason = CarePartialSizeReason(rawValue: rawPartialReason) {
            partialSizeReason = reason
        } else {
            throw .valueOutOfRange("unknown partial size reason \(rawPartialReason)")
        }
        let preservedCount = try Int(reader.readUInt8())
        guard preservedCount > 0, preservedCount <= CarePreservedDataKind.allCases.count else {
            throw .valueOutOfRange("preserved data count out of range \(preservedCount)")
        }
        var preserved: [CarePreservedDataKind] = []
        preserved.reserveCapacity(preservedCount)
        for _ in 0 ..< preservedCount {
            let rawKind = try reader.readUInt8()
            guard let kind = CarePreservedDataKind(rawValue: rawKind) else {
                throw .valueOutOfRange("unknown preserved data kind \(rawKind)")
            }
            preserved.append(kind)
        }
        return try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: appName,
            bundleID: bundleID,
            bundlePath: bundlePath,
            bundleSizeBytes: bundleSizeBytes,
            partialSizeReason: partialSizeReason,
            preservedData: preserved
        )
    }

    private static func encodeCareActionResult(
        _ result: CareActionResult,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUInt8(Tag.careActionResult.rawValue)
        writer.writeUUID(result.requestID)
        writer.writeBool(result.previewID != nil)
        if let previewID = result.previewID {
            writer.writeUUID(previewID)
        }
        writer.writeUInt8(result.action.rawValue)
        writer.writeUInt8(result.status.rawValue)
        writer.writeUInt32(result.removedCount)
        writer.writeUInt64(result.freedBytes)
        try encodeSkippedEntries(result.skippedEntries, into: &writer)
        writer.writeUInt32(result.omittedSkippedCount)
    }

    private static func decodeCareActionResult(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> CareActionResult {
        let requestID = try reader.readUUID()
        let previewID = try reader.readBool() ? reader.readUUID() : nil
        let rawAction = try reader.readUInt8()
        guard let action = CareActionKind(rawValue: rawAction) else {
            throw .valueOutOfRange("unknown care action kind \(rawAction)")
        }
        let status = try decodeCareStatus(&reader)
        let removedCount = try reader.readUInt32()
        let freedBytes = try reader.readUInt64()
        let skippedEntries = try decodeSkippedEntries(&reader)
        let omittedSkippedCount = try reader.readUInt32()
        return try CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: action,
            status: status,
            removedCount: removedCount,
            freedBytes: freedBytes,
            skippedEntries: skippedEntries,
            omittedSkippedCount: omittedSkippedCount
        )
    }

    static func decodeCareStatus(_ reader: inout BinaryReader) throws(ProtocolError) -> CareActionStatus {
        let raw = try reader.readUInt8()
        guard let status = CareActionStatus(rawValue: raw) else {
            throw .valueOutOfRange("unknown care action status \(raw)")
        }
        return status
    }

    static func encodeSkippedEntries(
        _ entries: [CareSkippedEntry],
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard entries.count <= CareWireLimits.maxSkippedEntries else {
            throw .valueOutOfRange("skipped entry count exceeds \(CareWireLimits.maxSkippedEntries)")
        }
        writer.writeUInt16(UInt16(entries.count))
        for entry in entries {
            try writer.writeString(entry.path, maxBytes: CareWireLimits.maxPathBytes)
            writer.writeUInt8(entry.reason.rawValue)
        }
    }

    static func decodeSkippedEntries(_ reader: inout BinaryReader) throws(ProtocolError) -> [CareSkippedEntry] {
        let count = try Int(reader.readUInt16())
        guard count <= CareWireLimits.maxSkippedEntries else {
            throw .valueOutOfRange("skipped entry count exceeds \(CareWireLimits.maxSkippedEntries)")
        }
        var entries: [CareSkippedEntry] = []
        entries.reserveCapacity(min(count, 32))
        for _ in 0 ..< count {
            let path = try reader.readString(maxBytes: CareWireLimits.maxPathBytes)
            let rawReason = try reader.readUInt8()
            guard let reason = CareDenialReason(rawValue: rawReason) else {
                throw .valueOutOfRange("unknown care denial reason \(rawReason)")
            }
            try entries.append(CareSkippedEntry(path: path, reason: reason))
        }
        return entries
    }

    private static func decodeOptionalDenialReason(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> CareDenialReason? {
        guard try reader.readBool() else {
            return nil
        }
        let rawReason = try reader.readUInt8()
        guard let reason = CareDenialReason(rawValue: rawReason) else {
            throw .valueOutOfRange("unknown care denial reason \(rawReason)")
        }
        return reason
    }
}
