import Foundation

extension ControlMessage {
    func encodeUnlockMessage(_ writer: inout BinaryWriter) -> Bool {
        switch self {
        case let .hostLockState(state):
            writer.writeUInt8(Tag.hostLockState.rawValue)
            writer.writeBool(state.isScreenLocked)
            writer.writeBool(state.isRemoteUnlockEnabled)
            writer.writeBool(state.isRemoteUnlockConfigured)
            return true
        case let .requestUnlockChallenge(requestID):
            writer.writeUInt8(Tag.requestUnlockChallenge.rawValue)
            writer.writeUUID(requestID)
            return true
        case let .unlockChallenge(challenge):
            writer.writeUInt8(Tag.unlockChallenge.rawValue)
            writer.writeUUID(challenge.requestID)
            writer.writeUUID(challenge.challengeID)
            writer.writeRawBytes(challenge.nonce)
            writer.writeUInt64(challenge.expiresAtUnixSeconds)
            return true
        case let .submitUnlockApproval(approval):
            writer.writeUInt8(Tag.submitUnlockApproval.rawValue)
            writer.writeUUID(approval.requestID)
            writer.writeUUID(approval.challengeID)
            writer.writeRawBytes(approval.nonce)
            writer.writeUInt8(approval.biometricOutcome.rawValue)
            return true
        case let .unlockResult(result):
            writer.writeUInt8(Tag.unlockResult.rawValue)
            writer.writeUUID(result.requestID)
            writer.writeUInt8(result.status.rawValue)
            return true
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            return false
        }
    }

    static func decodeUnlockBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .hostLockState:
            return try .hostLockState(HostLockStatePayload(
                isScreenLocked: reader.readBool(),
                isRemoteUnlockEnabled: reader.readBool(),
                isRemoteUnlockConfigured: reader.readBool()
            ))
        case .requestUnlockChallenge:
            return try .requestUnlockChallenge(requestID: reader.readUUID())
        case .unlockChallenge:
            let requestID = try reader.readUUID()
            let challengeID = try reader.readUUID()
            let nonce = try reader.readRawBytes(count: UnlockChallengePayload.nonceByteCount)
            let expiresAt = try reader.readUInt64()
            return try .unlockChallenge(UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: expiresAt
            ))
        case .submitUnlockApproval:
            let requestID = try reader.readUUID()
            let challengeID = try reader.readUUID()
            let nonce = try reader.readRawBytes(count: UnlockChallengePayload.nonceByteCount)
            let rawOutcome = try reader.readUInt8()
            guard let outcome = BiometricUnlockClientOutcome(rawValue: rawOutcome) else {
                throw .valueOutOfRange("unknown biometric unlock outcome \(rawOutcome)")
            }
            return try .submitUnlockApproval(UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: outcome
            ))
        case .unlockResult:
            let requestID = try reader.readUUID()
            let rawStatus = try reader.readUInt8()
            guard let status = UnlockActionStatus(rawValue: rawStatus) else {
                throw .valueOutOfRange("unknown unlock action status \(rawStatus)")
            }
            return .unlockResult(UnlockResultPayload(requestID: requestID, status: status))
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .passwordTextFocus, .biometricReconfirm:
            return nil
        }
    }
}
