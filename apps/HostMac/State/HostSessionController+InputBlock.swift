import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

private extension InputEvent {
    var isPress: Bool {
        switch self {
        case let .pointerButton(_, isDown, _, _), let .key(_, isDown, _): isDown
        case .typedText, .dictatedText, .systemAction: true
        case let .device(input): input.step == .press
        case .pointerMove, .scroll, .contentZoom: false
        }
    }
}

extension HostSessionController {
    private static let inputBlockLookInterval = Duration.milliseconds(500)

    var currentInputBlock: InputBlockReason? {
        let mac = power.powerControlPort
        if mac.isScreenLockedForInput() {
            return .screenLocked
        }
        if surfaceState.isCaptureSuppressedByUserStop {
            return .sharingStopped
        }
        if isForcedViewOnly {
            return .accessibilityMissing
        }
        if isScreenRecordingUnavailable {
            return .screenRecordingMissing
        }
        if isViewOnly {
            return .viewOnly
        }
        if mac.isSecureEventInputEnabled() {
            return mac.isScreenLockedForInput() ? .screenLocked : .passwordField
        }
        return nil
    }

    private var reportedInputBlock: InputBlockReason? {
        currentInputBlock ?? (surfaceState.isFrontAppBlocked ? .accessibilityMissing : nil)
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
        guard await host.negotiatedFeatures(for: sessionID) != nil else {
            return
        }
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.inputBlockLookInterval)
                guard let self, self.isHosting, self.activeSessionID == sessionID, self.activeSessionWelcomeSent else {
                    return
                }
                if self.reportedInputBlock != self.surfaceState.lastSentInputBlock,
                   await !self.refusesRegularInput(sessionID: sessionID, on: host) {
                    await self.publishInputBlockIfChanged(sessionID: sessionID, on: host)
                }
                await self.publishMacPromptIfChanged(sessionID: sessionID, on: host)
            }
        }
    }

    func publishInputBlockIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        updateMicrophoneBlock()
        guard let negotiated = await host.negotiatedFeatures(for: sessionID),
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent
        else {
            return
        }
        let block = reportedInputBlock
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
