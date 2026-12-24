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

    func makeLiveMenuSendAuthorization() -> ControlSendAuthorization {
        let permitted = makeLiveAccessibilitySendAuthorization()
        let mac = power.powerControlPort
        let sharing = surfaceState.sharingMirror
        let isOpen: @Sendable () -> Bool = {
            sharing.isAllowed() && !mac.isScreenLockedForInput() && !mac.isSecureEventInputEnabled()
        }
        return ControlSendAuthorization(
            isAuthorized: { isOpen() && permitted.isAuthorized() },
            performAuthorizedSubmit: { submit in isOpen() && permitted.performAuthorizedSubmit(submit) },
            performSelectedSubmit: { body in
                permitted.performSelectedSubmit { isPermitted in body(isPermitted && isOpen()) }
            }
        )
    }

    private func sendMenuAnswer(
        _ outcome: MenuSearchOutcome,
        to requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard case .found = outcome,
              let names = menuAnswerFrame(outcome, to: requestID),
              let refusal = menuAnswerFrame(.inputBlocked(.passwordField), to: requestID)
        else {
            await sendControl(.menuSearchAnswer(requestID: requestID, outcome), sessionID: sessionID, on: host)
            return
        }
        _ = try? await host.sendSelectedFrame(
            primary: names,
            fallback: refusal,
            forSession: sessionID,
            authorization: makeLiveMenuSendAuthorization()
        )
    }

    private func menuAnswerFrame(_ outcome: MenuSearchOutcome, to requestID: UUID) -> WireFrame? {
        guard let payload = try? ControlMessage.menuSearchAnswer(requestID: requestID, outcome).encode() else {
            return nil
        }
        return try? WireFrame(channel: .control, payload: payload)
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
