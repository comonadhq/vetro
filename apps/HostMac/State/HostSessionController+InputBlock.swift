import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

private extension InputEvent {
    var isPress: Bool {
        switch self {
        case let .pointerButton(_, isDown, _, _), let .key(_, isDown, _, _): isDown
        case .typedText, .dictatedText, .systemAction: true
        case let .device(input): input.step == .press
        case .pointerMove, .scroll, .contentZoom: false
        }
    }
}

extension HostSessionController {
    private static let inputBlockLookInterval = Duration.milliseconds(500)

    var manualInputBlock: InputBlockReason? {
        if power.powerControlPort.isScreenLockedForInput() {
            return .screenLocked
        }
        if surfaceState.isCaptureSuppressedByUserStop {
            return .sharingStopped
        }
        if isForcedViewOnly {
            return .accessibilityMissing
        }
        if isScreenRecordingUnavailable || (activeSessionWelcomeSent && waitsForFirstPicture) {
            return .screenRecordingMissing
        }
        if isViewOnly || isRemoteInputPausedForLocalConfirmation {
            return .viewOnly
        }
        return nil
    }

    var currentInputBlock: InputBlockReason? {
        if let block = manualInputBlock {
            return block
        }
        let mac = power.powerControlPort
        if mac.isSecureEventInputEnabled() {
            return mac.isScreenLockedForInput() ? .screenLocked : .passwordField
        }
        return nil
    }

    func reportedInputBlock(for negotiated: ProtocolFeatureSet?) -> InputBlockReason? {
        let base = negotiated?.contains(.passwordTextFocus) == true ? manualInputBlock : currentInputBlock
        return base ?? (surfaceState.isFrontAppBlocked ? .accessibilityMissing : nil)
    }

    func lookAgainAtFrontApp(before event: InputEvent) {
        if surfaceState.isFrontAppBlocked, event.isPress {
            _ = refreshFrontAppBlock()
        }
    }

    func refreshFrontAppBlock() -> Bool {
        let front = frontmostAppObserver.frontmostBundleID.map(ControlTarget.app) ?? .everyApp
        let isBlocked = accessibilityPermission == .someApps && !accessibilityChecker.canControl(front)
        guard surfaceState.isFrontAppBlocked != isBlocked else {
            return false
        }
        surfaceState.isFrontAppBlocked = isBlocked
        return true
    }

    func watchInputBlock(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let negotiated = await host.negotiatedFeatures(for: sessionID) else {
            return
        }
        surfaceState.lastObservedSecureInput = power.powerControlPort.isSecureEventInputEnabled()
            && !power.powerControlPort.isScreenLockedForInput()
        if surfaceState.lastObservedSecureInput {
            prepareVirtualKeyboardInBackground()
        }
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.inputBlockLookInterval)
                guard let self, self.isHosting, self.activeSessionID == sessionID, self.activeSessionWelcomeSent else {
                    return
                }
                let secureInputNow = self.power.powerControlPort.isSecureEventInputEnabled()
                    && !self.power.powerControlPort.isScreenLockedForInput()
                if secureInputNow != self.surfaceState.lastObservedSecureInput {
                    self.surfaceState.lastObservedSecureInput = secureInputNow
                    self.productivity.clipboardEchoGuard.baseline(changeCount: self.hostPasteboard.changeCount)
                    if secureInputNow {
                        self.productivity.clipboardHandoffGeneration &+= 1
                        self.stopHostClipboardImage(cancelIncoming: true)
                        self.prepareVirtualKeyboardInBackground()
                    }
                    await self.publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
                    self.textFocusMayHaveChanged(sessionID: sessionID, on: host)
                }
                if self.reportedInputBlock(for: negotiated) != self.surfaceState.lastSentInputBlock,
                   await !self.refusesRegularInput(sessionID: sessionID, on: host) {
                    await self.publishInputBlockIfChanged(sessionID: sessionID, on: host)
                }
                await self.publishMacPromptIfChanged(sessionID: sessionID, on: host)
                await self.publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
            }
        }
    }

    func publishInputBlockIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        updateMicrophoneBlock()
        if activeSessionID == sessionID, activeSessionWelcomeSent, waitsForFirstPicture {
            await publishAdvertisedInputPolicyIfChanged(forSession: sessionID, on: host)
        }
        guard let negotiated = await host.negotiatedFeatures(for: sessionID),
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent
        else {
            return
        }
        let block = reportedInputBlock(for: negotiated)
        guard surfaceState.lastSentInputBlock != block else {
            return
        }
        surfaceState.lastSentInputBlock = block
        updateMacHandoff()
        guard negotiated.contains(.inputBlockReasons) else {
            return
        }
        await sendControl(.inputBlock(block), sessionID: sessionID, on: host)
        if block == nil {
            textFocusMayHaveChanged(sessionID: sessionID, on: host)
        }
    }
}
