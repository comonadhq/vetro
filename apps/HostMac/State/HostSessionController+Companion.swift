import AccessibilityReader
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func receiveCompanionCommand(_ message: ControlMessage, sessionID: UUID, on host: HostSessionArbiter) -> Bool {
        guard case let .device(.companion(id, revision, command)) = message else { return false }
        answers.companion.run { [weak self] in
            guard let self else { return }
            let result = await self.runCompanion(command, revision: revision, sessionID: sessionID, on: host)
            await self.sendControl(.device(.companionResult(id: id, result)), sessionID: sessionID, on: host)
        }
        return true
    }

    private func runCompanion(
        _ command: CompanionCommand,
        revision: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> CompanionResult {
        guard let phase = await acceptedInputPhase(sessionID: sessionID, on: host),
              let picture = await inputEngine.shownPicture, picture.revision == revision,
              activeSessionID == sessionID, activeSessionWelcomeSent, productivity.clientActivity == .foreground,
              currentInputBlock == nil, !surfaceState.isFrontAppBlocked,
              case .display = surfaceState.activeOutcome?.surface else { return .blocked }
        let app = ask.services.companion
        let live = makeLiveMenuSendAuthorization()
        guard live.isAuthorized() else { return .blocked }
        interruptAsk(.fingerTookOver)
        if command == .open {
            let result = await app.open()
            if result == .opened {
                await captureCoordinator.advanceFrameFence()
            }
            return result
        }
        guard let front = frontmostAppObserver.frontApp(),
              accessibilityChecker.canControl(.app(bundleID: front.app.bundleID.value)),
              app.isInFront(front.processID) else { return .needsField }
        let allowed: @Sendable () -> Bool = {
            !Task.isCancelled && app.isInFront(front.processID) && live.isAuthorized()
        }
        do {
            let result: CompanionResult
            switch command {
            case .open:
                return .failed
            case let .shortcut(key):
                result = try await inputEngine.sendCompanionShortcut(
                    key, surfaceRevision: revision, sessionID: sessionID, sessionPhase: phase, while: allowed
                )
            case let .insert(number, text):
                guard let target = await companionField(number, in: front, picture: picture),
                      activeSessionID == sessionID, currentInputBlock == nil,
                      productivity.clientActivity == .foreground else { return .needsField }
                result = try await inputEngine.performWhenInputAllowed(
                    surfaceRevision: revision,
                    sessionID: sessionID,
                    sessionPhase: phase,
                    unless: { allowed() ? nil : .blocked },
                    { target.insert(text, while: allowed) }
                )
            }
            await tellThePhoneOfALift(sessionID: sessionID, on: host)
            if result == .shortcutSent || result == .inserted || result == .unconfirmed {
                await captureCoordinator.advanceFrameFence()
            }
            textFocusMayHaveChanged(sessionID: sessionID, on: host)
            return result
        } catch {
            await recover(from: error, sessionID: sessionID, on: host)
            await tellThePhoneOfALift(sessionID: sessionID, on: host)
            return .blocked
        }
    }

    private func companionField(_ number: UInt32, in front: FrontApp, picture: ShownPicture) async -> CompanionField? {
        let focus = productivity.textFocus
        guard focus.sent?.field == number, let field = focus.field, field.processID == front.processID,
              let box = field.frame,
              picture.frame(x: box.minX, y: box.minY, width: box.width, height: box.height) != nil
        else { return nil }
        return await accessibilityReader.companionField(field)
    }
}
