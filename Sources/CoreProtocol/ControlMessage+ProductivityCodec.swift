import Foundation

extension ControlMessage {
    func encodeProductivityMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .clientActivity(activity):
            writer.writeUInt8(Tag.clientActivity.rawValue)
            writer.writeUInt8(activity.rawValue)
        case let .setAudioEnabled(enabled):
            writer.writeUInt8(Tag.setAudioEnabled.rawValue)
            writer.writeBool(enabled)
        case let .setMacCursorShown(isShown):
            writer.writeUInt8(Tag.setMacCursorShown.rawValue)
            writer.writeBool(isShown)
        case let .audioState(state):
            writer.writeUInt8(Tag.audioState.rawValue)
            try Self.encodeAudioStreamState(state, into: &writer)
        case let .fileTransfer(status):
            writer.writeUInt8(Tag.fileTransfer.rawValue)
            try Self.encodeFileTransferStatus(status, into: &writer)
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            return false
        }
        return true
    }

    static func decodeProductivityBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .clientActivity:
            let raw = try reader.readUInt8()
            guard let activity = ClientActivity(rawValue: raw) else {
                throw .valueOutOfRange("unknown client activity \(raw)")
            }
            return .clientActivity(activity)
        case .setAudioEnabled:
            return try .setAudioEnabled(reader.readBool())
        case .setMacCursorShown:
            return try .setMacCursorShown(reader.readBool())
        case .audioState:
            return try .audioState(decodeAudioStreamState(&reader))
        case .fileTransfer:
            return try .fileTransfer(decodeFileTransferStatus(&reader))
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .passwordTextFocus, .biometricReconfirm:
            return nil
        }
    }

    private static func encodeAudioStreamState(
        _ state: AudioStreamState,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch state {
        case let .streaming(codec, sampleRateHz, channelCount):
            guard sampleRateHz >= 8000, sampleRateHz <= 192_000 else {
                throw .valueOutOfRange("audio sample rate out of range")
            }
            guard channelCount == 1 || channelCount == 2 else {
                throw .valueOutOfRange("audio channel count must be 1 or 2")
            }
            writer.writeUInt8(1)
            writer.writeUInt8(codec.rawValue)
            writer.writeUInt32(sampleRateHz)
            writer.writeUInt8(channelCount)
        case let .silent(reason):
            writer.writeUInt8(2)
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeAudioStreamState(_ reader: inout BinaryReader) throws(ProtocolError) -> AudioStreamState {
        let kind = try reader.readUInt8()
        switch kind {
        case 1:
            let rawCodec = try reader.readUInt8()
            guard let codec = AudioCodec(rawValue: rawCodec) else {
                throw .valueOutOfRange("unknown audio codec \(rawCodec)")
            }
            let sampleRateHz = try reader.readUInt32()
            let channelCount = try reader.readUInt8()
            guard sampleRateHz >= 8000, sampleRateHz <= 192_000 else {
                throw .valueOutOfRange("audio sample rate out of range")
            }
            guard channelCount == 1 || channelCount == 2 else {
                throw .valueOutOfRange("audio channel count must be 1 or 2")
            }
            return .streaming(codec: codec, sampleRateHz: sampleRateHz, channelCount: channelCount)
        case 2:
            let rawReason = try reader.readUInt8()
            guard let reason = AudioSilenceReason(rawValue: rawReason) else {
                throw .valueOutOfRange("unknown audio silence reason \(rawReason)")
            }
            return .silent(reason)
        default:
            throw .valueOutOfRange("unknown audio stream state kind \(kind)")
        }
    }

    static func encodeFileTransferStatus(
        _ status: FileTransferStatus,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch status {
        case let .credit(transferID, creditLimit):
            guard creditLimit > 0, creditLimit <= FileByteCount.maximum else {
                throw .valueOutOfRange("file transfer credit limit out of range")
            }
            writer.writeUInt8(1)
            writer.writeUUID(transferID.rawValue)
            writer.writeUInt64(creditLimit)
        case let .saved(transferID, savedName):
            guard !savedName.isEmpty else {
                throw .valueOutOfRange("saved file name must not be empty")
            }
            writer.writeUInt8(2)
            writer.writeUUID(transferID.rawValue)
            try writer.writeString(savedName, maxBytes: FileTransferStatus.maxSavedNameBytes)
        case let .needsSpace(transferID, missingBytes):
            guard missingBytes > 0 else {
                throw .valueOutOfRange("missing space must not be zero")
            }
            writer.writeUInt8(4)
            writer.writeUUID(transferID.rawValue)
            writer.writeUInt64(missingBytes)
        case let .failed(transferID, failure):
            writer.writeUInt8(3)
            writer.writeUUID(transferID.rawValue)
            writer.writeUInt8(failure.rawValue)
        }
    }

    static func decodeFileTransferStatus(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> FileTransferStatus {
        let kind = try reader.readUInt8()
        let transferID = try FileTransferID(reader.readUUID())
        switch kind {
        case 1:
            let creditLimit = try reader.readUInt64()
            guard creditLimit > 0, creditLimit <= FileByteCount.maximum else {
                throw .valueOutOfRange("file transfer credit limit out of range")
            }
            return .credit(transferID, creditLimit: creditLimit)
        case 2:
            let savedName = try reader.readString(maxBytes: FileTransferStatus.maxSavedNameBytes)
            guard !savedName.isEmpty else {
                throw .valueOutOfRange("saved file name must not be empty")
            }
            return .saved(transferID, savedName: savedName)
        case 3:
            let rawFailure = try reader.readUInt8()
            guard let failure = FileTransferFailure(rawValue: rawFailure) else {
                throw .valueOutOfRange("unknown file transfer failure \(rawFailure)")
            }
            return .failed(transferID, failure)
        case 4:
            let missingBytes = try reader.readUInt64()
            guard missingBytes > 0 else {
                throw .valueOutOfRange("missing space must not be zero")
            }
            return .needsSpace(transferID, missingBytes: missingBytes)
        default:
            throw .valueOutOfRange("unknown file transfer status kind \(kind)")
        }
    }
}
