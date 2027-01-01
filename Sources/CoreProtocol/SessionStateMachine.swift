import Foundation

public enum SessionRole: Equatable, Sendable {
    case host
    case client
}

public enum SessionPhase: Equatable, Sendable {
    case awaitingHandshake
    case active(peerID: String, inputEnabled: Bool, activeDisplayID: UInt32?)
    case closed(reason: String)

    public var label: String {
        switch self {
        case .awaitingHandshake:
            "awaitingHandshake"
        case .active:
            "active"
        case .closed:
            "closed"
        }
    }
}

public enum SessionAction: Equatable, Sendable {
    case acceptControl(ControlMessage)
    case acceptInput(SurfaceInput)
    case acceptMedia(SessionMediaAction)
    case terminate(reason: RevokeSessionReason)
}

public struct SessionStateMachine: Equatable, Sendable {
    public let role: SessionRole
    public let requiresNegotiation: Bool
    public let localFeatures: ProtocolFeatureSet
    public private(set) var hasExchangedHello = false
    public private(set) var peerFeatures: ProtocolFeatureSet?
    public private(set) var negotiatedFeatures: ProtocolFeatureSet?
    public private(set) var phase: SessionPhase

    public var isNegotiated: Bool {
        hasExchangedHello || !requiresNegotiation
    }

    public init(
        role: SessionRole = .host,
        requiresNegotiation: Bool = false,
        localFeatures: ProtocolFeatureSet = .v1Baseline
    ) {
        self.role = role
        self.requiresNegotiation = requiresNegotiation
        self.localFeatures = localFeatures
        phase = .awaitingHandshake
    }

    public mutating func completeHandshake(
        peerID: String,
        inputEnabled: Bool,
        initialDisplayID: UInt32? = nil
    ) throws(ProtocolError) {
        guard phase == .awaitingHandshake else {
            throw .invalidState(expected: "awaitingHandshake", actual: phase.label)
        }
        phase = .active(peerID: peerID, inputEnabled: inputEnabled, activeDisplayID: initialDisplayID)
    }

    public mutating func setInputEnabled(_ enabled: Bool) throws(ProtocolError) {
        guard case let .active(peerID, _, activeDisplayID) = phase else {
            throw .invalidState(expected: "active", actual: phase.label)
        }
        phase = .active(peerID: peerID, inputEnabled: enabled, activeDisplayID: activeDisplayID)
    }

    public mutating func setActiveDisplayID(_ displayID: UInt32?) throws(ProtocolError) {
        guard case let .active(peerID, inputEnabled, _) = phase else {
            throw .invalidState(expected: "active", actual: phase.label)
        }
        phase = .active(peerID: peerID, inputEnabled: inputEnabled, activeDisplayID: displayID)
    }

    public mutating func close(reason: String) {
        phase = .closed(reason: reason)
        peerFeatures = nil
        negotiatedFeatures = nil
    }

    public mutating func handleIncomingFrame(_ frame: WireFrame) throws(ProtocolError) -> SessionAction {
        guard case let .active(peerID, inputEnabled, activeDisplayID) = phase else {
            throw .invalidState(expected: "active", actual: phase.label)
        }

        switch frame.channel {
        case .control:
            let message = try ControlMessage.decode(frame.payload)
            return try applyControl(message, peerID: peerID, displayID: activeDisplayID)
        case .input:
            guard role == .host else {
                throw .invalidState(expected: "hostRole", actual: "clientInput")
            }
            guard isNegotiated else {
                throw .invalidState(expected: "negotiated", actual: "awaitingNegotiation")
            }
            guard inputEnabled else {
                throw .inputDisabledByHost
            }
            let surfaceInput = try SurfaceInput.decode(frame.payload)
            guard surfaceInput.event.isKnown(to: negotiatedFeatures) else {
                throw .invalidState(expected: "inputFeature", actual: "featureNotNegotiated")
            }
            return .acceptInput(surfaceInput)
        case .video, .audio, .bulk:
            if frame.channel == .bulk, !isNegotiated {
                throw .invalidState(expected: "negotiated", actual: "awaitingNegotiation")
            }
            let action = try MediaFrameDecoder.decode(frame, receiver: role, features: negotiatedFeatures)
            if case let .acceptBulk(bulk) = action {
                try validateBulkFeature(bulk)
            }
            return .acceptMedia(action)
        }
    }

    private mutating func applyControl(
        _ message: ControlMessage,
        peerID: String,
        displayID: UInt32?
    ) throws(ProtocolError) -> SessionAction {
        try validateControlDirection(message)
        try validateNegotiationPhase(message)
        try validateFeatureNegotiation(message)
        switch message {
        case let .hello(hello):
            return try applyNegotiation(
                version: hello.protocolVersion,
                remoteFeatures: hello.features,
                message: message
            )
        case let .welcome(welcome):
            return try applyNegotiation(
                version: welcome.protocolVersion,
                remoteFeatures: welcome.features,
                message: message
            )
        case let .setInputEnabled(nextEnabled):
            phase = .active(peerID: peerID, inputEnabled: nextEnabled, activeDisplayID: displayID)
            return .acceptControl(message)
        case let .revokeSession(reason):
            close(reason: reason.label)
            return .terminate(reason: reason)
        case .selectDisplay, .focusWindow, .requestKeyframe, .ping, .pong,
             .clipboardFromHost, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync,
             .clientSignInRequest, .clientActivity, .setAudioEnabled, .setMacCursorShown,
             .audioState, .fileTransfer, .setClipboardSync, .clipboardPush,
             .clipboardPushResult, .frontmostApp,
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
            return .acceptControl(message)
        }
    }

    private mutating func applyNegotiation(
        version: UInt16,
        remoteFeatures: ProtocolFeatureSet,
        message: ControlMessage
    ) throws(ProtocolError) -> SessionAction {
        guard !hasExchangedHello else {
            throw .invalidState(expected: "awaitingNegotiation", actual: "negotiated")
        }
        guard version == ControlMessage.currentProtocolVersion else {
            throw .unsupportedProtocolVersion(version)
        }
        hasExchangedHello = true
        peerFeatures = remoteFeatures
        negotiatedFeatures = ProtocolFeatureSet.negotiateFeatures(localFeatures, remoteFeatures)
        return .acceptControl(message)
    }

    private func validateControlDirection(_ message: ControlMessage) throws(ProtocolError) {
        switch role {
        case .host:
            guard isAllowedOnHost(message) else {
                throw .invalidState(expected: "clientControl", actual: "hostOnlyControl")
            }
        case .client:
            guard isAllowedOnClient(message) else {
                throw .invalidState(expected: "hostControl", actual: "clientOnlyControl")
            }
        }
    }

    private func isAllowedOnHost(_ message: ControlMessage) -> Bool {
        switch message {
        case .hello, .selectDisplay, .focusWindow, .configureVirtualDisplay,
             .listWindows, .requestSurfaceSync, .requestKeyframe,
             .ping, .pong, .revokeSession, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .setClipboardSync, .clipboardPush,
             .lockMac, .sleepMac, .setResourceWatch,
             .listCareApps, .requestCarePreview, .confirmCarePreview, .cancelCarePreview,
             .checkHostUpdate, .installHostUpdate, .cancelHostUpdate,
             .requestUnlockChallenge, .submitUnlockApproval, .searchMenuCommands, .runMenuCommand,
             .setOnlyThisDisplay, .approvalAnswer, .jobRequest, .askRequest:
            true
        case let .touch(message):
            !message.isSentByHost
        case let .device(message):
            !message.isSentByHost
        case .welcome, .displaysUpdated, .windowList, .surfaceChanged, .setInputEnabled,
             .audioState, .fileTransfer, .clipboardFromHost, .clipboardPushResult, .frontmostApp,
             .powerActionResult, .resourceSnapshot,
             .careAppList, .carePreview, .careActionResult,
             .hostUpdateStatus, .hostWakeInfo, .hostLockState, .unlockChallenge, .unlockResult,
             .inputBlock, .menuSearchAnswer, .menuRunResult, .onlyThisDisplayState, .textFocus, .hostAddresses,
             .hostStatus, .approvalRequest, .approvalEnded, .jobState, .jobAnswerResult, .askState, .askReadiness,
             .macPrompt, .jobSign:
            false
        case let .cleanup(message):
            message.isFromClient
        case let .openApps(message):
            message.isFromClient
        case let .windows(message):
            message.isFromClient
        case let .clipboard(message):
            message.isFromClient
        case let .blackScreens(message):
            message.isFromClient
        case let .leaveField(message):
            message.isFromClient
        case let .passwordFill(message):
            message.isFromClient
        case let .biometricReconfirm(message):
            message.isFromClient
        }
    }

    private func isAllowedOnClient(_ message: ControlMessage) -> Bool {
        switch message {
        case .welcome, .setInputEnabled, .displaysUpdated, .windowList,
             .surfaceChanged, .ping, .pong, .revokeSession,
             .audioState, .fileTransfer, .clipboardFromHost, .clipboardPushResult, .frontmostApp,
             .powerActionResult, .resourceSnapshot,
             .careAppList, .carePreview, .careActionResult,
             .hostUpdateStatus, .hostWakeInfo, .hostLockState, .unlockChallenge, .unlockResult,
             .inputBlock, .menuSearchAnswer, .menuRunResult, .onlyThisDisplayState, .textFocus, .hostAddresses,
             .approvalRequest, .approvalEnded, .jobState, .jobAnswerResult, .askState, .askReadiness, .macPrompt,
             .jobSign:
            true
        case let .touch(message):
            message.isSentByHost
        case let .device(message):
            message.isSentByHost
        case .hello, .selectDisplay, .focusWindow, .configureVirtualDisplay,
             .listWindows, .requestSurfaceSync, .requestKeyframe, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .setClipboardSync, .clipboardPush,
             .lockMac, .sleepMac, .setResourceWatch,
             .listCareApps, .requestCarePreview, .confirmCarePreview, .cancelCarePreview,
             .checkHostUpdate, .installHostUpdate, .cancelHostUpdate,
             .requestUnlockChallenge, .submitUnlockApproval, .searchMenuCommands, .runMenuCommand,
             .setOnlyThisDisplay, .hostStatus,
             .approvalAnswer, .jobRequest, .askRequest:
            false
        case let .cleanup(message):
            !message.isFromClient
        case let .openApps(message):
            !message.isFromClient
        case let .windows(message):
            !message.isFromClient
        case let .clipboard(message):
            !message.isFromClient
        case let .blackScreens(message):
            !message.isFromClient
        case let .leaveField(message):
            !message.isFromClient
        case let .passwordFill(message):
            !message.isFromClient
        case let .biometricReconfirm(message):
            !message.isFromClient
        }
    }

    private func validateNegotiationPhase(_ message: ControlMessage) throws(ProtocolError) {
        let isAllowedNow = switch message {
        case .hello, .welcome, .ping, .pong:
            true
        case let .revokeSession(reason):
            reason.requiredFeature == nil || hasExchangedHello
        case .clientSignInRequest, .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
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
            hasExchangedHello
        case .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync:
            isNegotiated
        }
        guard isAllowedNow else {
            throw .invalidState(expected: "negotiated", actual: "awaitingNegotiation")
        }
    }
}

extension SessionStateMachine {
    private func validateFeatureNegotiation(_ message: ControlMessage) throws(ProtocolError) {
        let needed: (feature: ProtocolFeatureSet, name: String)? = if case let .device(message) = message {
            message.feature
        } else {
            requiredFeature(for: message) ?? message.answerFeature
        }
        guard let required = needed else {
            return
        }
        guard negotiatedFeatures?.contains(required.feature) == true else {
            throw .invalidState(expected: required.name, actual: "featureNotNegotiated")
        }
    }

    private func requiredFeature(for message: ControlMessage) -> (feature: ProtocolFeatureSet, name: String)? {
        switch message {
        case .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .revokeSession(reason: .hostUpdating):
            (.hostRemoteUpdate, "hostRemoteUpdate")
        case .hostWakeInfo:
            (.wakeOnLAN, "wakeOnLAN")
        case .hostLockState, .requestUnlockChallenge, .unlockChallenge, .submitUnlockApproval, .unlockResult:
            (.biometricLockScreenUnlock, "biometricLockScreenUnlock")
        case .inputBlock:
            (.inputBlockReasons, "inputBlockReasons")
        case .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult:
            (.menuCommands, "menuCommands")
        case .revokeSession(reason: .hostQuit):
            (.quitReason, "quitReason")
        case .setMacCursorShown:
            (.macCursorChoice, "macCursorChoice")
        case .setOnlyThisDisplay, .onlyThisDisplayState:
            (.onlyThisDisplay, "onlyThisDisplay")
        case let .textFocus(focus):
            focus?.isPassword == true
                ? ([.textEntry, .passwordTextFocus], "passwordTextFocus")
                : (.textEntry, "textEntry")
        case .hostAddresses:
            (.newAddresses, "newAddresses")
        case .cleanup, .openApps, .windows, .clipboard, .fileTransfer, .clipboardPushResult, .blackScreens, .touch:
            requiredMacToolFeature(for: message)
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .clipboardFromHost, .revokeSession, .configureVirtualDisplay,
             .displaysUpdated, .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync,
             .clientSignInRequest, .clientActivity, .setAudioEnabled, .audioState,
             .setClipboardSync, .clipboardPush, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult, .hostStatus,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            nil
        }
    }
}

private extension SessionStateMachine {
    func requiredMacToolFeature(
        for message: ControlMessage
    ) -> (feature: ProtocolFeatureSet, name: String)? {
        switch message {
        case .cleanup, .openApps: (.groupedCleanup, "groupedCleanup")
        case .windows(.icons), .windows(.icon): (.windowIcons, "windowIcons")
        case .windows: (.windowArrangement, "windowArrangement")
        case .clipboard: (.clipboardImages, "clipboardImages")
        case .fileTransfer(.needsSpace), .fileTransfer(.failed(_, .screenLocked)), .clipboardPushResult(
            _,
            .screenLocked
        ):
            (.largeFiles, "largeFiles")
        case .blackScreens: (.blackScreens, "blackScreens")
        case .touch: (.touchContent, "touchContent")
        default: nil
        }
    }

    func validateBulkFeature(_ frame: BulkFrame) throws(ProtocolError) {
        var needsImages = role == .client
        if case .imageOffer = frame {
            needsImages = true
        }
        guard !needsImages || negotiatedFeatures?.contains(.clipboardImages) == true else {
            throw .invalidState(expected: "negotiated clipboardImages", actual: "missing feature")
        }
        if case let .offer(offer) = frame, offer.size.value > FileByteCount.maximum(for: negotiatedFeatures ?? []) {
            throw .invalidState(expected: "negotiated largeFiles", actual: "missing feature")
        }
    }
}
