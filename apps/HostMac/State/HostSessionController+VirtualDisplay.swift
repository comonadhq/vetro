import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import RateControl

enum VirtualDisplayMutationOutcome {
    case superseded
    case viewOnlyBlocked(restoreDisplayID: UInt32?, restoreAspect: DisplayAspect?)
    case disabled
    case configured(resolution: VirtualDisplayResolution, hadVirtualBefore: Bool, request: VirtualDisplayRequest)
}

extension HostSessionController {
    func performSerializedVirtualDisplayMutation(
        request: VirtualDisplayRequest?,
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualDisplayMutationOutcome {
        var result: VirtualDisplayMutationOutcome = .superseded
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self else { return }
            result = await self.runVirtualDisplayMutation(request: request, opEpoch: opEpoch, sessionID: sessionID)
        }
        return result
    }

    private func runVirtualDisplayMutation(
        request: VirtualDisplayRequest?,
        opEpoch: UInt64,
        sessionID: UUID
    ) async -> VirtualDisplayMutationOutcome {
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return .superseded }
        guard !isViewOnly, !isForcedViewOnly else {
            return .viewOnlyBlocked(restoreDisplayID: nil, restoreAspect: nil)
        }
        await inputEngine.invalidateSurface(sessionID: sessionID, reason: .selection)
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return .superseded }
        let existingVirtualID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
        let previousRequest = surfaceState.activeVirtualRequest
        let previousAspect = surfaceState.activeVirtualAspect
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return .superseded }
        guard !isViewOnly, !isForcedViewOnly else {
            return .viewOnlyBlocked(restoreDisplayID: existingVirtualID, restoreAspect: previousAspect)
        }
        guard let request else {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: sessionID)
            surfaceState.activeVirtualAspect = nil
            surfaceState.activeVirtualRequest = nil
            return isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) ? .disabled : .superseded
        }
        let resolution = await virtualDisplayManager.configure(ownerID: sessionID, request: request)
        if !isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) {
            await rollbackVirtualDisplayMutation(
                sessionID: sessionID,
                existingVirtualID: existingVirtualID,
                previousRequest: previousRequest
            )
            return .superseded
        }
        if isViewOnly || isForcedViewOnly {
            await rollbackVirtualDisplayMutation(
                sessionID: sessionID,
                existingVirtualID: existingVirtualID,
                previousRequest: previousRequest
            )
            return .viewOnlyBlocked(restoreDisplayID: existingVirtualID, restoreAspect: previousAspect)
        }
        if case .virtualDisplay = resolution {
            surfaceState.activeVirtualRequest = request
        }
        return .configured(resolution: resolution, hadVirtualBefore: existingVirtualID != nil, request: request)
    }

    private func rollbackVirtualDisplayMutation(
        sessionID: UUID,
        existingVirtualID: UInt32?,
        previousRequest: VirtualDisplayRequest?
    ) async {
        if existingVirtualID == nil {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: sessionID)
            surfaceState.activeVirtualAspect = nil
            surfaceState.activeVirtualRequest = nil
        } else if let previousRequest {
            _ = await virtualDisplayManager.configure(ownerID: sessionID, request: previousRequest)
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
            let fallback = DisplayFallbackRequest(
                requestID: context.requestID,
                opEpoch: context.opEpoch,
                reason: .captureFailed,
                rejection: .captureFailed,
                sessionID: context.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
        } else {
            let unavailable = unavailableOutcome(
                for: error,
                requestID: context.requestID,
                rejection: .captureFailed
            )
            await publishSurfaceOutcome(unavailable, sessionID: context.sessionID, on: host)
        }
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
