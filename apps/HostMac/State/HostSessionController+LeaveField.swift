import AccessibilityReader
import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    private static let fieldLookInterval = Duration.milliseconds(50)

    func handleLeaveFieldMessage(_ message: LeaveFieldMessage, sessionID: UUID, on host: HostSessionArbiter) {
        guard case let .leave(number) = message else {
            return
        }
        let isBusy = fieldLeave.isRunning
        fieldLeave.isRunning = true
        Task { [weak self] in
            guard let self else {
                return
            }
            let peer = self.approvingPeer(sessionID: sessionID)
            let result = isBusy ? .notAllowedNow : await self.leaveField(sessionID: sessionID, on: host)
            await self.publishInputBlockIfChanged(sessionID: sessionID, on: host)
            let answer = ControlMessage.leaveField(.ended(number: number, result))
            self.sendNewest(answer, of: \.fieldLeaves, sessionID: sessionID, on: host)
            if !isBusy {
                self.fieldLeave.isRunning = false
            }
            if result == .left {
                await self.leaveACoveredWindow(sessionID: sessionID, on: host)
            }
            if result != .notAllowedNow, let peer {
                await self.logFieldLeave(result, by: peer)
            }
        }
    }

    private func leaveField(sessionID: UUID, on host: HostSessionArbiter) async -> LeaveFieldResult {
        guard case .active(_, inputEnabled: true, _) = await host.sessionPhase(for: sessionID),
              await evaluateInteractiveAccess(forSession: sessionID) == .allowed,
              currentInputBlock == .passwordField, macPromptFinder.openPrompt() == nil
        else {
            return .notAllowedNow
        }
        return await bringNextAppToFront()
    }

    private func leaveACoveredWindow(sessionID: UUID, on host: HostSessionArbiter) async {
        guard case let .window(shown) = activeSurfaceOutcome?.surface,
              shown.identity.ownerPID != frontmostAppObserver.frontmostProcessID
        else {
            return
        }
        await handleFocusedWindowGeometryInvalidated(sessionID: sessionID, on: host)
    }

    private func logFieldLeave(_ result: LeaveFieldResult, by peer: SessionPeer) async {
        let line = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: UUID(),
            auditAction: .leaveField,
            outcome: .fieldLeave(result)
        )
        let writer = care.approvalAuditWriter
        await approvalDesk.waitForLog { await writer.record(line) }
    }

    private func bringNextAppToFront() async -> LeaveFieldResult {
        let front = frontmostAppObserver.frontmostProcessID
        guard let next = NextApp.choice(after: front, among: fieldLeave.appSwitch.openApps()) else {
            return .stillOpen
        }
        await fieldLeave.appSwitch.bringToFront(next.processID)
        let end = ContinuousClock.now + fieldLeave.timeToClose
        while power.powerControlPort.isSecureEventInputEnabled() {
            guard ContinuousClock.now < end, await (try? Task.sleep(for: Self.fieldLookInterval)) != nil else {
                return .stillOpen
            }
        }
        return .left
    }
}
