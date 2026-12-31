import Foundation

extension ControlMessage {
    func encodeWakeMessage(_ writer: inout BinaryWriter) -> Bool {
        switch self {
        case let .hostWakeInfo(info):
            writer.writeUInt8(Tag.hostWakeInfo.rawValue)
            writer.writeUInt8(UInt8(info.macAddresses.count))
            for address in info.macAddresses {
                writer.writeRawBytes(address.rawBytes)
            }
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
             .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            return false
        }
    }

    static func decodeWakeBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .hostWakeInfo:
            let count = try Int(reader.readUInt8())
            guard count >= 1, count <= HostWakeInfo.maxMACAddresses else {
                throw .valueOutOfRange("hostWakeInfo count out of range \(count)")
            }
            var addresses: [MACAddress] = []
            addresses.reserveCapacity(count)
            for _ in 0 ..< count {
                let rawBytes = try reader.readRawBytes(count: MACAddress.byteCount)
                try addresses.append(MACAddress(bytes: rawBytes))
            }
            return try .hostWakeInfo(HostWakeInfo(macAddresses: addresses))
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostLockState, .requestUnlockChallenge, .unlockChallenge,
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
}
