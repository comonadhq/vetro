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
        try validateInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        let geometry = try readySurface(revision: surfaceRevision, sessionID: sessionID)
        if case let .window(windowGeometry) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(windowGeometry, target: .frontmostApplication))
        }
        hasUntoldLift = hasUntoldLift || tracker.hasHeldInputs
        enqueueAndDeliverReleases(reason: .gatedAction, canDeliverNow: false)
        try deliverPendingReleasesOrThrow()
        if let refusal = refusal() {
            return refusal
        }
        try validateInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        return action()
    }
}
