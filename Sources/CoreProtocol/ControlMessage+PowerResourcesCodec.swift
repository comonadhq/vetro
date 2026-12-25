import Foundation

extension ControlMessage {
    func encodePowerAndResourcesMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .lockMac(requestID):
            writer.writeUInt8(Tag.lockMac.rawValue)
            writer.writeUUID(requestID)
        case let .sleepMac(requestID):
            writer.writeUInt8(Tag.sleepMac.rawValue)
            writer.writeUUID(requestID)
        case let .powerActionResult(result):
            writer.writeUInt8(Tag.powerActionResult.rawValue)
            writer.writeUUID(result.requestID)
            writer.writeUInt8(result.action.rawValue)
            writer.writeUInt8(result.status.rawValue)
        case let .setResourceWatch(enabled):
            writer.writeUInt8(Tag.setResourceWatch.rawValue)
            writer.writeBool(enabled)
        case let .resourceSnapshot(snapshot):
            writer.writeUInt8(Tag.resourceSnapshot.rawValue)
            writer.writeUInt16(snapshot.cpuUsagePermille)
            writer.writeUInt64(snapshot.memoryUsedBytes)
            writer.writeUInt64(snapshot.memoryAvailableBytes)
            writer.writeUInt64(snapshot.memoryTotalBytes)
            writer.writeUInt64(snapshot.diskAvailableBytes)
            writer.writeUInt64(snapshot.diskTotalBytes)
            writer.writeUInt64(snapshot.uptimeSeconds)
            writer.writeBool(snapshot.battery != nil)
            if let battery = snapshot.battery {
                writer.writeUInt8(battery.percent)
                writer.writeBool(battery.isCharging)
            }
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses,
             .approvalRequest, .approvalAnswer, .approvalEnded,
             .jobRequest, .jobState, .jobSign, .jobAnswerResult, .askRequest, .askState, .macPrompt:
            return false
        }
        return true
    }

    static func decodePowerAndResourcesBody(
        tag: Tag,
        reader: inout BinaryReader
    ) throws(ProtocolError) -> Self? {
        switch tag {
        case .lockMac:
            return try .lockMac(requestID: reader.readUUID())
        case .sleepMac:
            return try .sleepMac(requestID: reader.readUUID())
        case .powerActionResult:
            let requestID = try reader.readUUID()
            let rawAction = try reader.readUInt8()
            guard let action = PowerActionKind(rawValue: rawAction) else {
                throw .valueOutOfRange("unknown power action kind \(rawAction)")
            }
            let rawStatus = try reader.readUInt8()
            guard let status = PowerActionStatus(rawValue: rawStatus) else {
                throw .valueOutOfRange("unknown power action status \(rawStatus)")
            }
            return .powerActionResult(PowerActionResult(requestID: requestID, action: action, status: status))
        case .setResourceWatch:
            return try .setResourceWatch(enabled: reader.readBool())
        case .resourceSnapshot:
            let cpuUsagePermille = try reader.readUInt16()
            let memoryUsedBytes = try reader.readUInt64()
            let memoryAvailableBytes = try reader.readUInt64()
            let memoryTotalBytes = try reader.readUInt64()
            let diskAvailableBytes = try reader.readUInt64()
            let diskTotalBytes = try reader.readUInt64()
            let uptimeSeconds = try reader.readUInt64()
            let battery: HostBatteryState? = if try reader.readBool() {
                try HostBatteryState(percent: reader.readUInt8(), isCharging: reader.readBool())
            } else {
                nil
            }
            let snapshot = try HostResourceSnapshot(
                cpuUsagePermille: cpuUsagePermille,
                memoryUsedBytes: memoryUsedBytes,
                memoryAvailableBytes: memoryAvailableBytes,
                memoryTotalBytes: memoryTotalBytes,
                diskAvailableBytes: diskAvailableBytes,
                diskTotalBytes: diskTotalBytes,
                uptimeSeconds: uptimeSeconds,
                battery: battery
            )
            return .resourceSnapshot(snapshot)
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses,
             .approvalRequest, .approvalAnswer, .approvalEnded,
             .jobRequest, .jobState, .jobSign, .jobAnswerResult, .askRequest, .askState, .macPrompt:
            return nil
        }
    }
}
