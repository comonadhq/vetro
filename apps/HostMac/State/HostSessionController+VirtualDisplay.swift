import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import RateControl

enum VirtualDisplayRollbackTarget {
    case display(displayID: UInt32, isVirtual: Bool, aspect: DisplayAspect?)
    case window(AdvertisedWindowEntry)
}

struct ViewOnlyRollbackPlan {
    let invalidatedSurface: Bool
    let restoreTarget: VirtualDisplayRollbackTarget?
    let rejection: SurfaceRejectionReason

    init(
        invalidatedSurface: Bool,
        restoreTarget: VirtualDisplayRollbackTarget?,
        rejection: SurfaceRejectionReason = .viewOnlyBlocked
    ) {
        self.invalidatedSurface = invalidatedSurface
        self.restoreTarget = restoreTarget
        self.rejection = rejection
    }
}

enum VirtualDisplayMutationOutcome {
    case superseded
    case viewOnlyBlocked(ViewOnlyRollbackPlan)
    case disabled
    case configured(resolution: VirtualDisplayResolution, hadVirtualBefore: Bool, request: VirtualDisplayRequest)
}

extension HostSessionController {
    private enum VirtualMutationPrecheck {
        case proceed(priorSurface: VirtualDisplayRollbackTarget?)
        case superseded
        case viewOnlyBlocked
        case accessibilityLost
    }

    private enum VirtualMutationPostcheck {
        case current
        case superseded
        case viewOnlyBlocked
    }

    func allowVirtualDisplayRequest(
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        let rejection: SurfaceRejectionReason
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: false, needsPicture: false) {
        case .sessionUnavailable:
            return false
        case .refusedViewOnly:
            rejection = .viewOnlyBlocked
        case .allowed where surfaceState.isCaptureSuppressedByUserStop:
            rejection = .captureFailed
        case .allowed:
            return true
        }
        await rejectPreservingCurrentSurface(
            requestID: requestID,
            rejection: rejection,
            sessionID: sessionID,
            on: host
        )
        return false
    }

    func performSerializedVirtualDisplayMutation(
        request: VirtualDisplayRequest?,
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualDisplayMutationOutcome {
        var precheck: VirtualMutationPrecheck = .superseded
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self else { return }
            precheck = await self.prepareVirtualDisplayMutation(opEpoch: opEpoch, sessionID: sessionID)
        }
        let priorSurface: VirtualDisplayRollbackTarget?
        switch precheck {
        case .superseded:
            return .superseded
        case .viewOnlyBlocked:
            return .viewOnlyBlocked(ViewOnlyRollbackPlan(invalidatedSurface: false, restoreTarget: nil))
        case .accessibilityLost:
            await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
                return .superseded
            }
            return .viewOnlyBlocked(ViewOnlyRollbackPlan(invalidatedSurface: false, restoreTarget: nil))
        case let .proceed(surface):
            priorSurface = surface
        }
        return await executeVirtualDisplayMutation(
            request: request,
            priorSurface: priorSurface,
            opEpoch: opEpoch,
            sessionID: sessionID
        )
    }

    private func prepareVirtualDisplayMutation(
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualMutationPrecheck {
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return .superseded }
        guard !isRemoteControlBlocked else { return .viewOnlyBlocked }
        guard accessibilityChecker.isAccessibilityTrusted() else { return .accessibilityLost }
        let priorSurface: VirtualDisplayRollbackTarget? = switch surfaceState.activeOutcome?.surface {
        case let .display(info):
            .display(displayID: info.displayID, isVirtual: info.isVirtual, aspect: info.aspect)
        case .window:
            surfaceState.activeWindowEntry.map { .window($0) }
        case .unavailable, .none:
            nil
        }
        surfaceState.activeWindowStreamID = nil
        await inputEngine.invalidateSurface(sessionID: sessionID, reason: .selection)
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return .superseded }
        return .proceed(priorSurface: priorSurface)
    }

    private func executeVirtualDisplayMutation(
        request: VirtualDisplayRequest?,
        priorSurface: VirtualDisplayRollbackTarget?,
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualDisplayMutationOutcome {
        let existingVirtualID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
        let previousRequest = surfaceState.activeVirtualRequest
        let previousAspect = surfaceState.activeVirtualAspect
        let rollbackTarget = makeRollbackTarget(
            existingVirtualID: existingVirtualID,
            previousAspect: previousAspect,
            priorSurface: priorSurface
        )
        switch await checkVirtualDisplayMutationPolicy(opEpoch: opEpoch, sessionID: sessionID) {
        case .superseded:
            return .superseded
        case .viewOnlyBlocked:
            return .viewOnlyBlocked(ViewOnlyRollbackPlan(invalidatedSurface: true, restoreTarget: rollbackTarget))
        case .current:
            break
        }
        let checker = accessibilityChecker
        let isAuthorized: @Sendable () -> Bool = { checker.isAccessibilityTrusted() }
        guard let request else {
            return await executeDisableVirtualDisplay(
                sessionID: sessionID,
                opEpoch: opEpoch,
                rollbackTarget: rollbackTarget,
                isAuthorized: isAuthorized
            )
        }
        let resolution = await virtualDisplayManager.configure(
            ownerID: sessionID,
            request: request,
            isAuthorized: isAuthorized
        )
        let didMutate = if case .virtualDisplay = resolution { true } else { false }
        switch await checkVirtualDisplayMutationPolicy(opEpoch: opEpoch, sessionID: sessionID) {
        case .superseded:
            if didMutate {
                await rollbackVirtualDisplayMutation(
                    sessionID: sessionID,
                    existingVirtualID: existingVirtualID,
                    previousRequest: previousRequest,
                    attemptedRequest: request
                )
            }
            return .superseded
        case .viewOnlyBlocked:
            if didMutate {
                await rollbackVirtualDisplayMutation(
                    sessionID: sessionID,
                    existingVirtualID: existingVirtualID,
                    previousRequest: previousRequest,
                    attemptedRequest: request
                )
            }
            return .viewOnlyBlocked(ViewOnlyRollbackPlan(invalidatedSurface: true, restoreTarget: rollbackTarget))
        case .current:
            if case .virtualDisplay = resolution {
                surfaceState.activeVirtualRequest = request
            }
            return .configured(resolution: resolution, hadVirtualBefore: existingVirtualID != nil, request: request)
        }
    }

    private func executeDisableVirtualDisplay(
        sessionID: UUID,
        opEpoch: UInt64,
        rollbackTarget: VirtualDisplayRollbackTarget?,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> VirtualDisplayMutationOutcome {
        switch await virtualDisplayManager.releaseIfAuthorized(
            ownerID: sessionID,
            isAuthorized: isAuthorized
        ) {
        case .unauthorized:
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
            return isSurfaceOperationCurrent(opEpoch, sessionID: sessionID)
                ? .viewOnlyBlocked(ViewOnlyRollbackPlan(invalidatedSurface: true, restoreTarget: rollbackTarget))
                : .superseded
        case .timedOutUnstarted:
            return isSurfaceOperationCurrent(opEpoch, sessionID: sessionID)
                ? .viewOnlyBlocked(
                    ViewOnlyRollbackPlan(
                        invalidatedSurface: true,
                        restoreTarget: rollbackTarget,
                        rejection: .virtualDisplayUnavailable
                    )
                )
                : .superseded
        case let .released(receipt):
            surfaceState.lastReleaseReceipt = receipt
            surfaceState.activeVirtualAspect = nil
            surfaceState.activeVirtualRequest = nil
            return isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) ? .disabled : .superseded
        }
    }

    private func checkVirtualDisplayMutationPolicy(
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualMutationPostcheck {
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            return .superseded
        }
        if isRemoteControlBlocked {
            return .viewOnlyBlocked
        }
        if !accessibilityChecker.isAccessibilityTrusted() {
            await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
            return isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) ? .viewOnlyBlocked : .superseded
        }
        var check: VirtualMutationPostcheck = .superseded
        var lostAccessibility = false
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self else { return }
            guard self.isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
                check = .superseded
                return
            }
            if self.isRemoteControlBlocked {
                check = .viewOnlyBlocked
                return
            }
            if !self.accessibilityChecker.isAccessibilityTrusted() {
                lostAccessibility = true
                check = .viewOnlyBlocked
                return
            }
            check = .current
        }
        if lostAccessibility {
            await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
                return .superseded
            }
        }
        return check
    }

    private func makeRollbackTarget(
        existingVirtualID: UInt32?,
        previousAspect: DisplayAspect?,
        priorSurface: VirtualDisplayRollbackTarget?
    ) -> VirtualDisplayRollbackTarget? {
        if case .window = priorSurface {
            return priorSurface
        }
        if let existingVirtualID {
            return .display(displayID: existingVirtualID, isVirtual: true, aspect: previousAspect)
        }
        if case .display = priorSurface {
            return priorSurface
        }
        return nil
    }

    private func rollbackVirtualDisplayMutation(
        sessionID: UUID,
        existingVirtualID: UInt32?,
        previousRequest: VirtualDisplayRequest?,
        attemptedRequest: VirtualDisplayRequest
    ) async {
        if existingVirtualID == nil {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: sessionID)
            surfaceState.activeVirtualAspect = nil
            surfaceState.activeVirtualRequest = nil
        } else if let previousRequest, previousRequest != attemptedRequest {
            _ = await virtualDisplayManager.configure(ownerID: sessionID, request: previousRequest)
        }
    }

    func publishViewOnlyRollbackOutcome(
        _ plan: ViewOnlyRollbackPlan,
        requestID: UUID,
        opEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
        guard plan.invalidatedSurface || surfaceState.activeOutcome == nil else {
            await rejectPreservingCurrentSurface(
                requestID: requestID,
                rejection: plan.rejection,
                sessionID: sessionID,
                on: host
            )
            return
        }
        guard let restoreTarget = plan.restoreTarget else {
            let fallback = DisplayFallbackRequest(
                requestID: requestID,
                opEpoch: opEpoch,
                reason: .noDisplays,
                rejection: plan.rejection,
                sessionID: sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
            return
        }
        switch restoreTarget {
        case let .window(entry):
            await startVerifiedWindowSurface(
                WindowSurfaceActivation(
                    entry: entry,
                    requestID: requestID,
                    opEpoch: opEpoch,
                    sessionID: sessionID,
                    rejection: plan.rejection
                ),
                on: host
            )
        case let .display(displayID, isVirtual, aspect):
            let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
            let options = DisplayActivationOptions(
                displayID: displayID,
                isVirtual: isVirtual,
                aspect: aspect,
                codec: surfaceState.activeCodec,
                welcomeGate: gate
            )
            let restored = await activateDisplaySurface(options, sessionID: sessionID)
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
            switch restored {
            case let .success(receipt):
                if let outcome = try? SurfaceOutcome(
                    requestID: requestID,
                    surfaceRevision: receipt.token.revision,
                    surface: receipt.surface,
                    rejection: plan.rejection
                ) {
                    await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
                }
            case let .failure(error):
                let unavailable = unavailableOutcome(for: error, requestID: requestID, rejection: plan.rejection)
                await publishSurfaceOutcome(unavailable, sessionID: sessionID, on: host)
            }
        }
    }

    func finishDisableVirtualDisplay(
        requestID: UUID,
        opEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            return
        }
        await pushLatestDisplays(sessionID: sessionID, on: host)
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            return
        }
        let fallback = DisplayFallbackRequest(
            requestID: requestID,
            opEpoch: opEpoch,
            reason: .noDisplays,
            rejection: nil,
            sessionID: sessionID
        )
        await fallbackToAvailableDisplay(fallback, on: host)
    }

    func applyVirtualDisplayResolution(
        _ resolution: VirtualDisplayResolution,
        context: VirtualDisplayApplyContext,
        on host: HostSessionArbiter
    ) async {
        let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
        switch resolution {
        case let .virtualDisplay(displayID, _):
            let options = DisplayActivationOptions(
                displayID: displayID,
                isVirtual: true,
                aspect: context.request.aspect,
                codec: surfaceState.activeCodec,
                welcomeGate: gate
            )
            let result = await activateDisplaySurface(options, sessionID: context.sessionID)
            guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
            switch result {
            case let .success(receipt):
                await pushLatestDisplays(sessionID: context.sessionID, on: host)
                guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
                if let outcome = try? SurfaceOutcome(
                    requestID: context.requestID,
                    surfaceRevision: receipt.token.revision,
                    surface: receipt.surface
                ) {
                    await publishSurfaceOutcome(outcome, sessionID: context.sessionID, on: host)
                }
            case let .failure(error):
                await handleVirtualDisplayCaptureFailure(error, context: context, on: host)
            }
        case let .unchanged(displayID, _, _):
            await handleVirtualDisplayApplyRejected(displayID: displayID, context: context, gate: gate, on: host)
        case .physicalDisplayRequired:
            let fallback = DisplayFallbackRequest(
                requestID: context.requestID,
                opEpoch: context.opEpoch,
                reason: .noDisplays,
                rejection: .virtualDisplayUnavailable,
                sessionID: context.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
        }
    }

    private func handleVirtualDisplayCaptureFailure(
        _ error: CaptureError,
        context: VirtualDisplayApplyContext,
        on host: HostSessionArbiter
    ) async {
        if !context.hadVirtualBefore {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: context.sessionID)
            surfaceState.activeVirtualAspect = nil
            surfaceState.activeVirtualRequest = nil
            guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
        }
        if error != .userStopped, !surfaceState.isCaptureSuppressedByUserStop {
            let fallback = DisplayFallbackRequest(
                requestID: context.requestID,
                opEpoch: context.opEpoch,
                reason: .captureFailed,
                rejection: context.hadVirtualBefore ? nil : .captureFailed,
                sessionID: context.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
            return
        }
        let unavailable = unavailableOutcome(for: error, requestID: context.requestID, rejection: .captureFailed)
        await publishSurfaceOutcome(unavailable, sessionID: context.sessionID, on: host)
    }

    private func handleVirtualDisplayApplyRejected(
        displayID: UInt32,
        context: VirtualDisplayApplyContext,
        gate: WelcomeFrameGate,
        on host: HostSessionArbiter
    ) async {
        let priorAspect = surfaceState.activeVirtualAspect ?? .viewport
        let options = DisplayActivationOptions(
            displayID: displayID,
            isVirtual: true,
            aspect: priorAspect,
            codec: surfaceState.activeCodec,
            welcomeGate: gate
        )
        let result = await activateDisplaySurface(options, sessionID: context.sessionID)
        guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
        switch result {
        case let .success(receipt):
            if let outcome = try? SurfaceOutcome(
                requestID: context.requestID,
                surfaceRevision: receipt.token.revision,
                surface: receipt.surface,
                rejection: .modeApplyRejected
            ) {
                await publishSurfaceOutcome(outcome, sessionID: context.sessionID, on: host)
            }
        case let .failure(error):
            let unavailable = unavailableOutcome(
                for: error,
                requestID: context.requestID,
                rejection: .modeApplyRejected
            )
            await publishSurfaceOutcome(unavailable, sessionID: context.sessionID, on: host)
        }
    }
}
