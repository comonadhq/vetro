import CoreProtocol
import Foundation

extension WorkspaceStore {
    var isClipboardSyncEnabled: Bool {
        productivity.isClipboardSyncEnabled
    }

    var clipboardPushStatus: ClientClipboardPushStatus {
        productivity.clipboardPushStatus
    }

    var droppedHostClipboardCount: Int {
        productivity.droppedHostClipboardCount
    }

    var currentClipboardPolicy: ClientClipboardPolicy {
        ClientClipboardPolicy(
            isClipboardSyncEnabled: productivity.isClipboardSyncEnabled,
            isConnected: connectionState.isConnected,
            isEffectiveInputEnabled: isEffectiveInputEnabled,
            isSceneActive: isSceneActive,
            isPrivacyLocked: faceIDLockController.shouldBlockVideoFrames
        )
    }

    func nextClipboardSyncGeneration(activate: Bool) -> UInt64 {
        productivity.clipboardSyncGeneration = productivity.clipboardSyncGeneration == UInt64.max
            ? 1
            : productivity.clipboardSyncGeneration + 1
        let generation = productivity.clipboardSyncGeneration
        productivity.activeClipboardSyncGeneration = activate ? generation : 0
        productivity.lastAppliedHostClipboardRevision = 0
        productivity.incomingImage = IncomingClipboardImage()
        productivity.hostClipboardNotice = nil
        return generation
    }

    func setClipboardSyncEnabled(_ enabled: Bool) async {
        productivity.isClipboardSyncEnabled = enabled
        productivityConfig.clipboardDefaults?.set(enabled, forKey: ClientClipboardPreference.storageKey)
        guard connectionState.isConnected else {
            productivity.activeClipboardSyncGeneration = 0
            return
        }
        if enabled {
            guard currentClipboardPolicy.effectiveActivity == .foreground else {
                productivity.activeClipboardSyncGeneration = 0
                return
            }
            let generation = nextClipboardSyncGeneration(activate: true)
            await sendClipboardEnableControl(generation: generation)
        } else {
            let generation = nextClipboardSyncGeneration(activate: false)
            await sendControlMessage(.setClipboardSync(enabled: false, generation: generation))
        }
    }

    func pushClipboardToHost() async {
        guard connectionState.isConnected else {
            return
        }
        if case .imageTooLarge = productivity.clipboardPushStatus {
            clearClipboardPush()
        }
        guard isEffectiveInputEnabled else {
            productivity.clipboardPushStatus = .blockedViewOnly
            return
        }
        guard !isMacLocked else {
            productivity.clipboardPushStatus = .macIsLocked
            return
        }
        guard !blocksManualInputOnMac else {
            showClipboardPause()
            return
        }
        guard currentClipboardPolicy.canPushClientClipboard else {
            return
        }
        guard !productivity.isClipboardImageOnItsWay else {
            if clientPasteboard.changeCount != productivity.sentCopyCount {
                productivity.clipboardPushStatus = .busy
            }
            return
        }
        if let type = clientPasteboard.imageType {
            guard !needsActionOnMac else {
                showClipboardPause()
                return
            }
            await pushClipboardImage(type)
            return
        }
        guard let text = clientPasteboard.readString(), !text.isEmpty else {
            productivity.clipboardPushStatus = .empty
            return
        }
        guard text.utf8.count <= ControlMessage.maxClipboardBytes else {
            productivity.clipboardPushStatus = .tooLarge
            return
        }
        let requestID = UUID()
        productivity.clipboardPushStatus = .sending(requestID: requestID)
        await sendControlMessage(.clipboardPush(requestID: requestID, text: text))
    }

    func pasteOnTheMac() async {
        guard clipboardPushStatus == .applied else {
            return
        }
        clearClipboardPush()
        guard inputBlockReason == nil else {
            showInputBlockNotice()
            return
        }
        await triggerShortcut(ShortcutPreset.universal.keyStroke(for: .paste))
    }

    func showClipboardPause() {
        if screenState.macPrompt?.pausesHostClipboardSync == true {
            screenState.isMacPromptNoticeVisible = true
        } else {
            showInputBlockNotice()
        }
    }

    func handleIncomingClipboardFromHost(generation: UInt64, revision: UInt64, text: String) {
        guard !needsActionOnMac, !isMacLocked else {
            productivity.droppedHostClipboardCount += 1
            return
        }
        let decision = currentClipboardPolicy.receiveHostClipboard(
            generation: generation,
            revision: revision,
            text: text,
            expectedGeneration: productivity.activeClipboardSyncGeneration,
            lastAppliedRevision: productivity.lastAppliedHostClipboardRevision
        )
        switch decision {
        case let .apply(acceptedRevision, acceptedText):
            productivity.lastAppliedHostClipboardRevision = acceptedRevision
            productivity.hostClipboardNotice = nil
            clientPasteboard.writeString(acceptedText)
        case .dropPrivacyLocked, .dropInactive, .dropSyncDisabled, .dropStaleGeneration, .dropStaleRevision:
            productivity.droppedHostClipboardCount += 1
        }
    }

    func handleIncomingClipboardPushResult(requestID: UUID, result: ClipboardPushResult) {
        if case let .sending(pendingID) = productivity.clipboardPushStatus, pendingID != requestID {
            return
        }
        switch result {
        case .applied:
            productivity.clipboardPushStatus = .applied
        case .viewOnly:
            productivity.clipboardPushStatus = .blockedViewOnly
        case .screenLocked:
            productivity.clipboardPushStatus = .macIsLocked
        case .duplicate:
            productivity.clipboardPushStatus = .duplicate
        }
    }

    func dismissClipboardPushStatus() {
        if case .sending = productivity.clipboardPushStatus {
            return
        }
        clearClipboardPush()
    }
}
