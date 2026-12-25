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
    var currentInputBlock: InputBlockReason? {
        if power.powerControlPort.isScreenLockedForInput() {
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
        if power.powerControlPort.isSecureEventInputEnabled() {
            return .passwordField
        }
        return nil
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

    func publishInputBlockIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.inputBlockReasons),
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent
        else {
            return
        }
        let block = currentInputBlock ?? (surfaceState.isFrontAppBlocked ? .accessibilityMissing : nil)
        guard surfaceState.lastSentInputBlock != block else {
            return
        }
        surfaceState.lastSentInputBlock = block
        await sendControl(.inputBlock(block), sessionID: sessionID, on: host)
        if block == nil {
            textFocusMayHaveChanged(sessionID: sessionID, on: host)
        }
    }
}
