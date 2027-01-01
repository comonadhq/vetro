import CoreProtocol
import Foundation

struct BlockedPanel: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case onTheMac
        case unlock
        case unlocking
        case chooseDisplay
    }

    let reason: InputBlockReason
    let title: LocalizedStringResource
    var sentence: LocalizedStringResource?
    var step = Step.onTheMac

    var words: String {
        [title, sentence].compactMap(\.self).map { String(localized: $0) }.joined(separator: " ")
    }

    static func of(
        _ reason: InputBlockReason,
        macName: String,
        lockedMac: LockedMacStep,
        isUnlocking: Bool = false,
        problem: LocalizedStringResource? = nil
    ) -> Self {
        switch reason {
        case .screenLocked where isUnlocking:
            BlockedPanel(reason: reason, title: "Unlocking Mac...", step: .unlocking)
        case .screenLocked:
            locked(macName: macName, lockedMac: lockedMac, problem: problem)
        case .viewOnly:
            BlockedPanel(
                reason: reason,
                title: "You can only watch.",
                sentence: "View-Only is on. Turn it off in Vetro on the Mac."
            )
        case .sharingStopped:
            BlockedPanel(reason: reason, title: reason.title, step: .chooseDisplay)
        case .screenRecordingMissing, .accessibilityMissing, .passwordField:
            BlockedPanel(reason: reason, title: reason.title, sentence: reason.nextStep(lockedMac: lockedMac))
        }
    }

    private static func locked(
        macName: String,
        lockedMac: LockedMacStep,
        problem: LocalizedStringResource?
    ) -> Self {
        switch lockedMac {
        case .unlockHere:
            BlockedPanel(
                reason: .screenLocked,
                title: problem == nil ? "\(macName) is locked." : "\(macName) is still locked.",
                sentence: problem,
                step: .unlock
            )
        case .needsIPhone, .turnOnRemoteUnlock, .finishRemoteUnlock, .unlockAtTheMac:
            BlockedPanel(reason: .screenLocked, title: "\(macName) is locked.", sentence: lockedMac.wayOut)
        }
    }
}

extension WorkspaceStore {
    var blockedPanel: BlockedPanel? {
        guard let reason = blockOfTheWholeMac, !faceIDLockController.shouldBlockVideoFrames else {
            return nil
        }
        let isLockOver = reason == .screenLocked && macUnlockState.hostLockState?.isScreenLocked == false
        let isMacAsking = reason == .viewOnly && biometricReconfirmState.isWaitingForMac
        guard !isLockOver, !isMacAsking else {
            return nil
        }
        return .of(
            reason,
            macName: macDisplayName,
            lockedMac: lockedMacStep,
            isUnlocking: macUnlockState.isInProgress,
            problem: macUnlockState.isFailureNotice ? macUnlockState.noticeMessage : nil
        )
    }

    var blockedMessage: OpenMessage? {
        blockedPanel.map { panel in
            let number = panel.reason == .screenLocked ? macUnlockState.noticeCount : 0
            return OpenMessage(.inputBlock, key: "\(number) \(panel.words)", words: panel.words)
        }
    }

    var showsAnswerPanel: Bool {
        isApprovalPanelOpen || isAnswerPanelOpen && blockedPanel == nil
    }
}
