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
            cancelMenuSearch()
            productivity.wantedMenuSearch = requestID
            productivity.menuSearchWork.run { [weak self] in
                guard let self, productivity.wantedMenuSearch == requestID else {
                    return
                }
                let search = Task { await self.answerSearch(requestID, for: text, sessionID: sessionID, on: host) }
                productivity.menuSearchTask = search
                await search.value
            }
            return true
        case let .runMenuCommand(requestID, surfaceRevision, command):
            cancelMenuSearch()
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

    func cancelMenuSearch() {
        productivity.menuSearchTask?.cancel()
        productivity.wantedMenuSearch = nil
    }

    private func answerSearch(
        _ requestID: UUID,
        for text: MenuSearchText,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        _ = await host.resolvedSessionPhase(for: sessionID)
        if surfaceState.lastSentInputBlock != nil {
            await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        }
        guard let outcome = await menuSearchOutcome(for: text), !Task.isCancelled, activeSessionID == sessionID else {
            return
        }
        await sendMenuAnswer(outcome, to: requestID, sessionID: sessionID, on: host)
    }

    func makeLiveMenuSendAuthorization() -> ControlSendAuthorization {
        let mac = power.powerControlPort
        let sharing = surfaceState.sharingMirror
        return makeSendAuthorizationOnAnOpenMac { sharing.isAllowed() && !mac.isSecureEventInputEnabled() }
    }

    func makeSendAuthorizationOnAnOpenMac(
        while isPermittedToo: @escaping @Sendable () -> Bool = { true }
    ) -> ControlSendAuthorization {
        let permitted = makeLiveAccessibilitySendAuthorization()
        let mac = power.powerControlPort
        let isOpen: @Sendable () -> Bool = { !mac.isScreenLockedForInput() && isPermittedToo() }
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
            let outcome: MenuRunOutcome
            do {
                outcome = try await inputEngine.performWhenInputAllowed(
                    surfaceRevision: surfaceRevision,
                    sessionID: sessionID,
                    sessionPhase: phase,
                    unless: press.refusal,
                    press.perform
                )
            } catch {
                await recover(from: error, sessionID: sessionID, on: host)
                outcome = currentInputBlock.map(MenuRunOutcome.inputBlocked) ?? Self.menuRefusal(for: error)
            }
            await tellThePhoneOfALift(sessionID: sessionID, on: host)
            if outcome == .pressed || outcome == .unconfirmed {
                await captureCoordinator.advanceFrameFence()
            }
            return outcome
        }
    }

    private static func menuRefusal(for error: InputEngineError) -> MenuRunOutcome {
        if let reason = error.blockReason {
            return .inputBlocked(reason)
        }
        return error == .focusedApplicationNotFrontmost ? .appNotInFront : .notReady
    }
}

extension InputEngineError {
    var blockReason: InputBlockReason? {
        switch self {
        case .screenLocked: .screenLocked
        case .secureEventInputActive: .passwordField
        case .accessibilityPermissionMissing: .accessibilityMissing
        case .protocolViolation(.inputDisabledByHost): .viewOnly
        default: nil
        }
    }
}
