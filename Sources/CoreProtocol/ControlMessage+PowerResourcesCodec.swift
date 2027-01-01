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
            Self.encodeSnapshot(snapshot, into: &writer)
        case let .hostStatus(message):
            writer.writeUInt8(Tag.hostStatus.rawValue)
            Self.encodeHostStatus(message, into: &writer)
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
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .windows,
             .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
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
            return try .resourceSnapshot(decodeSnapshot(&reader))
        case .hostStatus:
            return try .hostStatus(decodeHostStatus(&reader))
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
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .windows,
             .clipboard, .blackScreens,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .passwordTextFocus, .biometricReconfirm:
            return nil
        }
    }
}
