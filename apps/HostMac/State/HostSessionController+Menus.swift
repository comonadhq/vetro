import AccessibilityReader
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func handleMenuControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .searchMenuCommands(requestID, text):
            productivity.menuSearchTask?.cancel()
            productivity.menuSearchTask = Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                if self.surfaceState.lastSentInputBlock != nil {
                    await self.publishInputBlockIfChanged(sessionID: sessionID, on: host)
                }
                guard let outcome = await self.menuSearchOutcome(for: text),
                      !Task.isCancelled, self.activeSessionID == sessionID
                else {
                    return
                }
                await self.sendMenuAnswer(outcome, to: requestID, sessionID: sessionID, on: host)
            }
            return true
        case let .runMenuCommand(requestID, surfaceRevision, command):
            productivity.menuSearchTask?.cancel()
            let outcome = await runMenuCommand(
                command,
                surfaceRevision: surfaceRevision,
                sessionID: sessionID,
                on: host
            )
            await sendControl(.menuRunResult(requestID: requestID, outcome), sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func makeLiveInputSendAuthorization() -> ControlSendAuthorization {
        let permitted = makeLiveAccessibilitySendAuthorization()
        let mac = power.powerControlPort
        let isOpen: @Sendable () -> Bool = { !mac.isScreenLockedForInput() && !mac.isSecureEventInputEnabled() }
        return ControlSendAuthorization(
            isAuthorized: { isOpen() && permitted.isAuthorized() },
            performAuthorizedSubmit: { submit in isOpen() && permitted.performAuthorizedSubmit(submit) }
        )
    }

    private func sendMenuAnswer(
        _ outcome: MenuSearchOutcome,
        to requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard case .found = outcome,
              let payload = try? ControlMessage.menuSearchAnswer(requestID: requestID, outcome).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            await sendControl(.menuSearchAnswer(requestID: requestID, outcome), sessionID: sessionID, on: host)
            return
        }
        let isSent = try? await host.sendFrameIfAuthorized(
            frame,
            forSession: sessionID,
            authorization: makeLiveInputSendAuthorization()
        )
        if isSent == false, let block = currentInputBlock {
            await sendControl(
                .menuSearchAnswer(requestID: requestID, .inputBlocked(block)),
                sessionID: sessionID,
                on: host
            )
        }
    }

    private func menuSearchOutcome(for text: MenuSearchText) async -> MenuSearchOutcome? {
        if let block = currentInputBlock {
            return .inputBlocked(block)
        }
        guard let front = frontmostAppObserver.frontApp() else {
            return .noMenus
        }
        let outcome = await accessibilityReader.searchMenus(for: text, in: front)
        return currentInputBlock.map(MenuSearchOutcome.inputBlocked) ?? outcome
    }

    private func runMenuCommand(
        _ command: MenuCommandName,
        surfaceRevision: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> MenuRunOutcome {
        guard let phase = await acceptedInputPhase(sessionID: sessionID, on: host) else {
            return currentInputBlock.map(MenuRunOutcome.inputBlocked) ?? .notReady
        }
        guard let front = frontmostAppObserver.frontApp() else {
            return .appNotInFront
        }
        switch await accessibilityReader.prepare(command, in: front) {
        case let .refused(outcome):
            return outcome
        case let .ready(press):
            do {
                return try await inputEngine.performWhenInputAllowed(
                    surfaceRevision: surfaceRevision,
                    sessionID: sessionID,
                    sessionPhase: phase,
                    unless: press.refusal,
                    press.perform
                )
            } catch {
                await recover(from: error, sessionID: sessionID, on: host)
                return currentInputBlock.map(MenuRunOutcome.inputBlocked) ?? Self.menuRefusal(for: error)
            }
        }
    }

    private static func menuRefusal(for error: InputEngineError) -> MenuRunOutcome {
        switch error {
        case .screenLocked: .inputBlocked(.screenLocked)
        case .secureEventInputActive: .inputBlocked(.passwordField)
        case .accessibilityPermissionMissing: .inputBlocked(.accessibilityMissing)
        case .protocolViolation(.inputDisabledByHost): .inputBlocked(.viewOnly)
        case .focusedApplicationNotFrontmost: .appNotInFront
        default: .notReady
        }
    }
}
