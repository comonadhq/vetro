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

    func setClipboardSyncEnabled(_ enabled: Bool) async {
        productivity.clipboardToggleEpoch &+= 1
        let toggleEpoch = productivity.clipboardToggleEpoch
        let sessionToken = activeSessionToken
        productivity.isClipboardSyncEnabled = enabled
        productivityConfig.clipboardDefaults?.set(enabled, forKey: ClientClipboardPreference.storageKey)
        guard connectionState.isConnected, productivity.clipboardToggleEpoch == toggleEpoch,
              activeSessionToken == sessionToken else {
            return
        }
        await sendControlMessage(.setClipboardSync(enabled))
    }

    func pushClipboardToHost() async {
        guard connectionState.isConnected else {
            return
        }
        guard isEffectiveInputEnabled else {
            productivity.clipboardPushStatus = .blockedViewOnly
            return
        }
        guard currentClipboardPolicy.canPushClientClipboard else {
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

    func handleIncomingClipboardFromHost(revision: UInt64, text: String) {
        let decision = currentClipboardPolicy.receiveHostClipboard(
            revision: revision,
            text: text,
            lastAppliedRevision: productivity.lastAppliedHostClipboardRevision
        )
        switch decision {
        case let .apply(acceptedRevision, acceptedText):
            productivity.lastAppliedHostClipboardRevision = acceptedRevision
            clientPasteboard.writeString(acceptedText)
        case .dropPrivacyLocked, .dropInactive, .dropSyncDisabled, .dropStaleRevision:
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
        case .duplicate:
            productivity.clipboardPushStatus = .duplicate
        }
    }

    func dismissClipboardPushStatus() {
        if case .sending = productivity.clipboardPushStatus {
            return
        }
        productivity.clipboardPushStatus = .idle
    }
}
