import Foundation
import Observation

struct SurfaceLaunchSheetDismissal: Equatable, Sendable {
    var epoch: UInt64 = 0
    var keepsPlanPage = false
    var keepsCleanup = false
    var keepsPhotos = false
}

struct PendingSurfaceConnect: Equatable, Sendable {
    let sequence: UInt64
    let token: UUID
    let cancelEpoch: UInt64
}

struct OSSurfaceLaunchRequest: Equatable, Sendable {
    let sequence: UInt64
    let target: WidgetLaunchTarget
    let source: OSSurfaceLaunchSource
}

enum OSSurfaceLaunchDecision: Equatable, Sendable {
    case deferredUntilReady(OSSurfaceLaunchRequest)
    case deduplicated(OSSurfaceLaunchRequest)
    case readyToExecute(OSSurfaceLaunchRequest)
    case refusedWhilePairing
}

enum OSSurfaceLaunchOutcome: Equatable, Sendable {
    case startedConnect(hostID: UUID)
    case alreadyConnected(hostID: UUID)
    case filteredLobbyToGroup(groupID: UUID, matchingHostCount: Int)
    case deferred(OSSurfaceLaunchRequest)
    case refusedWhilePairing
    case hostNotFound(UUID)
    case groupNotFound(UUID)
    case groupEmpty(UUID)
    case keychainLocked
    case needsPlan
    case invalidURL(WidgetLaunchError)
    case cancelled
    case connectFailed(String)
}

struct OSSurfaceLaunchState: Equatable, Sendable {
    var isHydrated = false
    var isSceneActive = false
    var isBlockedForPrivacy = false
    var observedLockGeneration: UInt64 = 0
    var cancelEpoch: UInt64 = 0
    var nextSequence: UInt64 = 1
    var pendingRequest: OSSurfaceLaunchRequest?
    var inFlightRequest: OSSurfaceLaunchRequest?
    var awaitingWelcomeRequest: OSSurfaceLaunchRequest?
    var awaitingWelcomeHostID: UUID?
    var awaitingWelcomeCancelEpoch: UInt64?
    var lastOutcome: OSSurfaceLaunchOutcome?

    var canExecuteNow: Bool {
        isHydrated && !isBlockedForPrivacy && isSceneActive
    }
}

struct OSSurfaceLifecycleTransition: Equatable, Sendable {
    let shouldCancelActiveDial: Bool
    let shouldDrainPending: Bool
}

@MainActor
@Observable
final class OSSurfaceLaunchCoordinator {
    private(set) var state: OSSurfaceLaunchState
    @ObservationIgnored private var outcomesBySequence: [UInt64: OSSurfaceLaunchOutcome] = [:]

    init(
        isHydrated: Bool = false,
        isSceneActive: Bool = false,
        isBlockedForPrivacy: Bool = false,
        lockGeneration: UInt64 = 0
    ) {
        state = OSSurfaceLaunchState(
            isHydrated: isHydrated,
            isSceneActive: isSceneActive,
            isBlockedForPrivacy: isBlockedForPrivacy,
            observedLockGeneration: lockGeneration
        )
    }

    var pendingRequest: OSSurfaceLaunchRequest? {
        state.pendingRequest
    }

    var inFlightRequest: OSSurfaceLaunchRequest? {
        state.inFlightRequest
    }

    var awaitingWelcomeRequest: OSSurfaceLaunchRequest? {
        state.awaitingWelcomeRequest
    }

    var lastOutcome: OSSurfaceLaunchOutcome? {
        state.lastOutcome
    }

    var hasReadyPendingRequest: Bool {
        state.canExecuteNow && state.pendingRequest != nil && state.inFlightRequest == nil
    }

    func outcome(for sequence: UInt64) -> OSSurfaceLaunchOutcome? {
        outcomesBySequence[sequence]
    }

    func queueSurfaceLaunch(
        target: WidgetLaunchTarget,
        source: OSSurfaceLaunchSource,
        isPairing: Bool
    ) -> OSSurfaceLaunchDecision {
        guard !isPairing else {
            state.lastOutcome = .refusedWhilePairing
            return .refusedWhilePairing
        }
        if let pending = state.pendingRequest, pending.target == target {
            return .deduplicated(pending)
        }
        if let inFlight = state.inFlightRequest,
           inFlight.target == target,
           state.pendingRequest == nil {
            return .deduplicated(inFlight)
        }
        if let awaiting = state.awaitingWelcomeRequest,
           state.pendingRequest == nil,
           state.inFlightRequest == nil,
           matchesAwaitingWelcome(target: target, awaiting: awaiting) {
            return .deduplicated(awaiting)
        }
        if let superseded = state.pendingRequest {
            recordOutcome(.cancelled, for: superseded.sequence)
        }
        clearAwaitingWelcomeState()
        let request = OSSurfaceLaunchRequest(
            sequence: state.nextSequence,
            target: target,
            source: source
        )
        state.nextSequence &+= 1
        state.pendingRequest = request
        if state.canExecuteNow {
            return .readyToExecute(request)
        }
        state.lastOutcome = .deferred(request)
        return .deferredUntilReady(request)
    }

    func recordInvalidURL(_ error: WidgetLaunchError) {
        state.lastOutcome = .invalidURL(error)
    }

    func claimNextReadyRequest() -> (request: OSSurfaceLaunchRequest, cancelEpoch: UInt64)? {
        guard state.canExecuteNow,
              state.inFlightRequest == nil,
              let request = state.pendingRequest
        else {
            return nil
        }
        state.pendingRequest = nil
        state.inFlightRequest = request
        return (request, state.cancelEpoch)
    }

    func isRequestStillCurrent(_ request: OSSurfaceLaunchRequest, cancelEpoch: UInt64) -> Bool {
        state.canExecuteNow
            && state.cancelEpoch == cancelEpoch
            && state.inFlightRequest == request
            && state.pendingRequest == nil
    }

    @discardableResult
    func finishRequest(
        _ request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64,
        outcome: OSSurfaceLaunchOutcome,
        isAwaitingWelcome: Bool = false
    ) -> Bool {
        guard state.inFlightRequest == request, state.cancelEpoch == cancelEpoch else {
            if outcomesBySequence[request.sequence] == nil {
                recordOutcome(.cancelled, for: request.sequence)
            }
            return hasReadyPendingRequest
        }
        state.inFlightRequest = nil
        let wasSuperseded = state.pendingRequest != nil || !state.canExecuteNow
        let resolvedOutcome: OSSurfaceLaunchOutcome = wasSuperseded ? .cancelled : outcome
        if !wasSuperseded, isAwaitingWelcome, case let .startedConnect(hostID) = resolvedOutcome {
            state.awaitingWelcomeRequest = request
            state.awaitingWelcomeHostID = hostID
            state.awaitingWelcomeCancelEpoch = cancelEpoch
        } else if state.awaitingWelcomeRequest?.sequence == request.sequence {
            clearAwaitingWelcomeState()
        }
        state.lastOutcome = resolvedOutcome
        recordOutcome(resolvedOutcome, for: request.sequence)
        return hasReadyPendingRequest
    }

    func canActivateAwaitingWelcome(sequence: UInt64, cancelEpoch: UInt64) -> Bool {
        guard state.canExecuteNow,
              state.cancelEpoch == cancelEpoch,
              state.pendingRequest == nil
        else {
            return false
        }
        if state.inFlightRequest?.sequence == sequence {
            return true
        }
        return state.inFlightRequest == nil
            && state.awaitingWelcomeRequest?.sequence == sequence
            && state.awaitingWelcomeCancelEpoch == cancelEpoch
    }

    func clearAwaitingWelcome(sequence: UInt64) {
        if state.awaitingWelcomeRequest?.sequence == sequence {
            clearAwaitingWelcomeState()
        }
    }

    func cancelInFlight(sequence: UInt64) {
        guard state.inFlightRequest?.sequence == sequence else {
            return
        }
        state.inFlightRequest = nil
        recordOutcome(.cancelled, for: sequence)
    }

    func cancelPendingAlert() {
        guard let request = state.pendingRequest, request.source == .alert else { return }
        recordOutcome(.cancelled, for: request.sequence)
        state.pendingRequest = nil
    }

    func markHydrated() -> Bool {
        state.isHydrated = true
        return state.canExecuteNow && state.pendingRequest != nil && state.inFlightRequest == nil
    }

    func reconcileLifecycle(
        isBlockedForPrivacy: Bool,
        isSceneActive: Bool,
        lockGeneration: UInt64,
        didEnterBackground: Bool
    ) -> OSSurfaceLifecycleTransition {
        let wasBlocked = state.isBlockedForPrivacy
        let lockGenerationChanged = lockGeneration != state.observedLockGeneration
        let newlyBlockedForPrivacy = !wasBlocked && isBlockedForPrivacy
        let isReturn = !state.isSceneActive && isSceneActive && !didEnterBackground
        state.isBlockedForPrivacy = isBlockedForPrivacy
        state.isSceneActive = isSceneActive
        state.observedLockGeneration = lockGeneration

        if didEnterBackground || lockGenerationChanged || newlyBlockedForPrivacy {
            let hadWork = cancelActiveRequests(keepsPending: isReturn)
            return OSSurfaceLifecycleTransition(
                shouldCancelActiveDial: hadWork || didEnterBackground || isBlockedForPrivacy,
                shouldDrainPending: false
            )
        }

        guard state.canExecuteNow else {
            return OSSurfaceLifecycleTransition(shouldCancelActiveDial: false, shouldDrainPending: false)
        }
        return OSSurfaceLifecycleTransition(
            shouldCancelActiveDial: false,
            shouldDrainPending: state.pendingRequest != nil && state.inFlightRequest == nil
        )
    }

    @discardableResult
    func handleBiometricAuthCancelled() -> Bool {
        cancelActiveRequests(keepsPending: false)
    }

    private func cancelActiveRequests(keepsPending: Bool) -> Bool {
        let dropped = keepsPending ? nil : state.pendingRequest
        let hadWork = dropped != nil || state.inFlightRequest != nil || state.awaitingWelcomeRequest != nil
        if let dropped {
            recordOutcome(.cancelled, for: dropped.sequence)
            state.pendingRequest = nil
        }
        if let inFlight = state.inFlightRequest {
            recordOutcome(.cancelled, for: inFlight.sequence)
        }
        clearAwaitingWelcomeState()
        state.cancelEpoch &+= 1
        state.inFlightRequest = nil
        if hadWork {
            state.lastOutcome = .cancelled
        }
        return hadWork
    }

    private func matchesAwaitingWelcome(
        target: WidgetLaunchTarget,
        awaiting: OSSurfaceLaunchRequest
    ) -> Bool {
        if awaiting.target == target {
            return true
        }
        return switch target {
        case let .host(hostID), let .freeUpSpace(hostID): state.awaitingWelcomeHostID == hostID
        case .group: false
        }
    }

    private func clearAwaitingWelcomeState() {
        state.awaitingWelcomeRequest = nil
        state.awaitingWelcomeHostID = nil
        state.awaitingWelcomeCancelEpoch = nil
    }

    private func recordOutcome(_ outcome: OSSurfaceLaunchOutcome, for sequence: UInt64) {
        outcomesBySequence[sequence] = outcome
        if outcomesBySequence.count > 16, let oldest = outcomesBySequence.keys.min() {
            outcomesBySequence.removeValue(forKey: oldest)
        }
    }
}
