import Foundation

extension ControlMessage {
    func encodeHostUpdateMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case .checkHostUpdate:
            writer.writeUInt8(Tag.checkHostUpdate.rawValue)
        case let .hostUpdateStatus(payload):
            try Self.encodeHostUpdateStatus(payload, into: &writer)
        case let .installHostUpdate(expectedVersion, expectedBuild):
            let validated = try HostUpdateVersionInfo(version: expectedVersion, build: expectedBuild)
            writer.writeUInt8(Tag.installHostUpdate.rawValue)
            try Self.encodeHostUpdateVersionInfo(validated, into: &writer)
        case .cancelHostUpdate:
            writer.writeUInt8(Tag.cancelHostUpdate.rawValue)
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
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

    static func decodeHostUpdateBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .checkHostUpdate:
            return .checkHostUpdate
        case .hostUpdateStatus:
            return try .hostUpdateStatus(decodeHostUpdateStatus(&reader))
        case .installHostUpdate:
            let versionInfo = try decodeHostUpdateVersionInfo(&reader)
            return .installHostUpdate(expectedVersion: versionInfo.version, expectedBuild: versionInfo.build)
        case .cancelHostUpdate:
            return .cancelHostUpdate
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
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

    private static func encodeHostUpdateVersionInfo(
        _ info: HostUpdateVersionInfo,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        try writer.writeString(info.version, maxBytes: HostUpdateWireLimits.maxVersionBytes)
        try writer.writeString(info.build, maxBytes: HostUpdateWireLimits.maxBuildBytes)
    }

    private static func decodeHostUpdateVersionInfo(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> HostUpdateVersionInfo {
        let version = try reader.readString(maxBytes: HostUpdateWireLimits.maxVersionBytes)
        let build = try reader.readString(maxBytes: HostUpdateWireLimits.maxBuildBytes)
        return try HostUpdateVersionInfo(version: version, build: build)
    }

    private static func encodeHostUpdateStatus(
        _ payload: HostUpdateStatusPayload,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeUInt8(Tag.hostUpdateStatus.rawValue)
        try encodeHostUpdateVersionInfo(payload.current, into: &writer)
        switch payload.state {
        case .idle:
            writer.writeUInt8(1)
        case .checking:
            writer.writeUInt8(2)
        case .upToDate:
            writer.writeUInt8(3)
        case let .available(info):
            writer.writeUInt8(4)
            try encodeHostUpdateVersionInfo(info.available, into: &writer)
            try writer.writeString(info.releaseNotesSummary, maxBytes: HostUpdateWireLimits.maxReleaseNotesBytes)
        case let .downloading(progressPercent):
            writer.writeUInt8(5)
            writer.writeUInt8(progressPercent)
        case let .extracting(progressPercent):
            writer.writeUInt8(6)
            writer.writeUInt8(progressPercent)
        case let .readyToInstall(versionInfo):
            writer.writeUInt8(7)
            try encodeHostUpdateVersionInfo(versionInfo, into: &writer)
        case let .installing(versionInfo):
            writer.writeUInt8(8)
            try encodeHostUpdateVersionInfo(versionInfo, into: &writer)
        case let .relaunching(versionInfo):
            writer.writeUInt8(9)
            try encodeHostUpdateVersionInfo(versionInfo, into: &writer)
        case let .unavailable(reason):
            writer.writeUInt8(10)
            writer.writeUInt8(reason.rawValue)
        case let .failed(reason):
            writer.writeUInt8(11)
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeHostUpdateStatus(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> HostUpdateStatusPayload {
        let current = try decodeHostUpdateVersionInfo(&reader)
        let kind = try reader.readUInt8()
        let state: HostUpdateState
        switch kind {
        case 1:
            state = .idle
        case 2:
            state = .checking
        case 3:
            state = .upToDate
        case 4:
            let availableVersion = try decodeHostUpdateVersionInfo(&reader)
            let notes = try reader.readString(maxBytes: HostUpdateWireLimits.maxReleaseNotesBytes)
            state = try .available(HostUpdateAvailableInfo(available: availableVersion, releaseNotesSummary: notes))
        case 5:
            state = try .downloading(progressPercent: reader.readUInt8())
        case 6:
            state = try .extracting(progressPercent: reader.readUInt8())
        case 7:
            state = try .readyToInstall(decodeHostUpdateVersionInfo(&reader))
        case 8:
            state = try .installing(decodeHostUpdateVersionInfo(&reader))
        case 9:
            state = try .relaunching(decodeHostUpdateVersionInfo(&reader))
        case 10:
            state = try .unavailable(decodeHostUpdateFailureReason(&reader))
        case 11:
            state = try .failed(decodeHostUpdateFailureReason(&reader))
        default:
            throw .valueOutOfRange("unknown host update state kind \(kind)")
        }
        return try HostUpdateStatusPayload(current: current, state: state)
    }

    private static func decodeHostUpdateFailureReason(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> HostUpdateFailureReason {
        let raw = try reader.readUInt8()
        guard let reason = HostUpdateFailureReason(rawValue: raw) else {
            throw .valueOutOfRange("unknown host update failure reason \(raw)")
        }
        return reason
    }
}
