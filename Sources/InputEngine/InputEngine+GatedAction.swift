import CoreProtocol
import Foundation

public extension InputEngine {
    func performWhenInputAllowed<Outcome: Sendable>(
        surfaceRevision: UInt64,
        sessionID: UUID,
        sessionPhase: SessionPhase,
        unless refusal: @Sendable () -> Outcome?,
        _ action: @Sendable () -> Outcome
    ) throws(InputEngineError) -> Outcome {
        try validateAutomatedInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        let geometry = try readySurface(revision: surfaceRevision, sessionID: sessionID)
        if case let .window(windowGeometry) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(windowGeometry, target: .frontmostApplication))
        }
        hasUntoldLift = hasUntoldLift || tracker.hasPress
        enqueueAndDeliverReleases(reason: .gatedAction, canDeliverNow: false)
        try deliverPendingReleasesOrThrow()
        if let refusal = refusal() {
            return refusal
        }
        try validateAutomatedInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        return action()
    }
}

public extension InputEngine {
    func performLocalAction(
        in bundleID: String,
        while allowed: @Sendable () -> Bool,
        unless refusal: @Sendable () -> AskEnd?,
        _ action: @Sendable () -> AskEnd
    ) -> AskEnd {
        func block() -> AskEnd? {
            guard allowed(), activeSessionID == nil, !Task.isCancelled else { return .stopped }
            if sessionSecurityChecker.isScreenLocked() { return .blocked(.screenLocked) }
            if sessionSecurityChecker.isSecureEventInputEnabled() { return .blocked(.passwordField) }
            guard permissionChecker.isAccessibilityTrusted(), permissionChecker.canControl(.app(bundleID: bundleID))
            else { return .blocked(.accessibilityMissing) }
            return nil
        }
        if let reason = block() ?? refusal() ?? block() { return reason }
        return action()
    }
}

public extension InputEngine {
    func sendCompanionShortcut(
        _ key: ShortcutKeyStroke,
        surfaceRevision: UInt64,
        sessionID: UUID,
        sessionPhase: SessionPhase,
        while allowed: @Sendable () -> Bool
    ) throws(InputEngineError) -> CompanionResult {
        guard CompanionCommand.canOpen(with: key) else { return .failed }
        let outcome: CompanionResult = try performWhenInputAllowed(
            surfaceRevision: surfaceRevision,
            sessionID: sessionID,
            sessionPhase: sessionPhase,
            unless: { allowed() ? nil : .blocked },
            { .shortcutSent }
        )
        guard outcome == .shortcutSent, allowed() else { return .blocked }
        for event in key.inputEvents {
            try validateAutomatedInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
            guard let input = try? SurfaceInput(surfaceRevision: surfaceRevision, event: event) else {
                return .blocked
            }
            try handleSurfaceInput(input, sessionID: sessionID, sessionPhase: sessionPhase)
        }
        return .shortcutSent
    }
}
