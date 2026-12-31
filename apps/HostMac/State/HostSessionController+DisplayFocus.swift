import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import VirtualDisplayRuntime

struct HostDisplaySurfaceState {
    var activeOutcome: SurfaceOutcome?
    var activeCodec: VideoCodec = .hevc
    var activeWelcomeGate: WelcomeFrameGate?
    var windowCatalogRevision = RevisionCounter()
    var advertisedWindows: [WindowIdentity: AdvertisedWindowEntry] = [:]
    var activeVirtualAspect: DisplayAspect?
    var activeVirtualRequest: VirtualDisplayRequest?
    var lastReleaseReceipt: DisplayReleaseReceipt?
    var surfaceStatusSummary: String?
    var displayObserver: DisplayReconfigurationObserver?
    var surfaceOperationEpoch: UInt64 = 0
    var activeWindowStreamID: UUID?
    var activeDisplayStreamID: UUID?
    var activeWindowEntry: AdvertisedWindowEntry?
    var pendingSurfaceActivationTokens: Set<UUID> = []
    var hasDeferredDisplayCheck = false
    var owesFirstOutcome = false
    var owesBlackScreens = false
    var hasDeferredWindowFallback = false
    var hasDeferredUnlockRecovery = false
    var isUnlockCaptureRestartInFlight = false
    var observedLockCycle: UInt64 = 0
    var recoveredLockCycle: UInt64?
    var inactiveFollowUpLockCycleUsed: UInt64?
    let sharingMirror = InteractivePolicyMirror()
    var isCaptureSuppressedByUserStop = false {
        didSet { sharingMirror.setAllowed(!isCaptureSuppressedByUserStop) }
    }

    var lastAdvertisedInputEnabled: Bool?
    var lastSentInputBlock: InputBlockReason?
    var lastObservedSecureInput = false
    var lastSentPasswordFillState: PasswordFillStatePayload?
    var lastSentAddresses: HostAddressList?
    var isFrontAppBlocked = false
    var blackScreensWish: UUID?
    var lastSentBlackScreens = false
    var lastSentMacPrompt: OpenMacPrompt?
    var macPromptNews = MacPromptNews()
    var handoff = MacHandoff()

    mutating func resetForNewSession() {
        self = HostDisplaySurfaceState(
            activeCodec: activeCodec,
            lastReleaseReceipt: lastReleaseReceipt,
            displayObserver: displayObserver,
            surfaceOperationEpoch: surfaceOperationEpoch &+ 1,
            isCaptureSuppressedByUserStop: isCaptureSuppressedByUserStop
        )
        sharingMirror.setAllowed(!isCaptureSuppressedByUserStop)
    }
}

extension HostSessionController {
    var hasReadySurface: Bool {
        (surfaceState.activeOutcome?.surfaceRevision ?? 0) > 0
    }

    var isScreenRecordingUnavailable: Bool {
        surfaceState.activeOutcome?.surface == .unavailable(.screenRecordingDenied)
    }

    var advertisedInputPolicyEnabled: Bool {
        !isViewOnly && !isForcedViewOnly && !isScreenRecordingUnavailable
    }

    var activeSurfaceOutcome: SurfaceOutcome? {
        surfaceState.activeOutcome
    }

    var surfaceStatusSummary: String? {
        surfaceState.surfaceStatusSummary
    }

    var lastVirtualDisplayReleaseReceipt: DisplayReleaseReceipt? {
        surfaceState.lastReleaseReceipt
    }

    func installDisplayReconfigurationObserver() {
        guard surfaceState.displayObserver == nil else {
            return
        }
        surfaceState.displayObserver = DisplayReconfigurationObserver { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleSystemDisplaysReconfigured()
            }
        }
    }

    func stopDisplayReconfigurationObserver() {
        surfaceState.displayObserver = nil
    }

    func markHostingStopped() -> StoppedHostingSnapshot {
        power.callGate.disarmAll()
        disarmAndCancelRemoteUpdate()
        stopHostingObservers()
        hostingEpoch &+= 1
        inputPolicyEpoch &+= 1
        pairingOfferEpoch &+= 1
        let retiringSessionID = activeSessionID
        isHosting = false
        cancelSessionEndTimer()
        listeningPort = nil
        surfaceState.activeWelcomeGate?.close()
        surfaceState.isCaptureSuppressedByUserStop = false
        clearTailnetAdvert(summary: "Stopped")
        activePairingOffer = nil
        forgetLocalNetwork()
        followTailscaleWait()
        resolvePendingManualSAS(false)
        resolvePendingQuickTunnelApproval(false)
        pairingRegistry.invalidateActiveTicketsImmediately()
        let grant = clearActiveSessionState()
        return StoppedHostingSnapshot(epoch: hostingEpoch, sessionID: retiringSessionID, grant: grant)
    }

    func awaitPriorHostingStop(_ task: Task<Void, Never>?, deadline: ContinuousClock.Instant?) async {
        guard let task else { return }
        if let deadline {
            _ = await TeardownDeadline.wait(for: task, until: deadline)
        } else {
            await task.value
        }
    }

    func subDeadline(within deadline: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let budget = min(teardownStepCap, ContinuousClock.now.duration(to: deadline) / 3)
        return ContinuousClock.now + max(.zero, budget)
    }

    func finishHostingStop(
        _ stopped: StoppedHostingSnapshot,
        deadline: ContinuousClock.Instant,
        boundFullShutdown: Bool
    ) async {
        await endConnection(ofSession: stopped.sessionID, reason: .hostStopped, until: subDeadline(within: deadline))
        await endPairingOnArbiter()
        stopTunnelCongestionSampler()
        stopDisplayReconfigurationObserver()
        stopHostingObservers()
        let endSessionTask = Task { @MainActor [weak self] in
            await self?.endSessionSerialized(nil, reason: .stopHosting)
        }
        _ = await TeardownDeadline.wait(for: endSessionTask, until: subDeadline(within: deadline))
        await stopProductivity(forSession: nil, revokedGrant: stopped.grant, until: subDeadline(within: deadline))
        await returnWindows(of: stopped.sessionID, until: deadline)
        if let retiringSessionID = stopped.sessionID {
            let invalidateTask = Task { [virtualDisplayManager] in
                await virtualDisplayManager.invalidateOwner(retiringSessionID)
            }
            _ = await TeardownDeadline.wait(for: invalidateTask, until: subDeadline(within: deadline))
        }
        let captureStopTask = Task { [captureCoordinator] in
            await captureCoordinator.stop()
        }
        _ = await TeardownDeadline.wait(for: captureStopTask, until: subDeadline(within: deadline))
        surfaceState.lastReleaseReceipt = await virtualDisplayManager.releaseAll(deadline: deadline)
        let networkStopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await stopNetwork()
        }
        await awaitPriorHostingStop(networkStopTask, deadline: boundFullShutdown ? deadline : nil)
        if hostingEpoch == stopped.epoch {
            clearActiveSessionState()
        }
    }

    func retireSessionSurface(
        _ sessionID: UUID?,
        releaseInputReason: InputReleaseReason?,
        revokedGrant: DetachedFileWriteGrant? = nil
    ) async {
        let deadline = ContinuousClock.now + .milliseconds(750)
        let targetGrant = revokedGrant ?? detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
        if let releaseInputReason {
            let inputTask = Task { @MainActor [weak self] in
                await self?.endSessionSerialized(sessionID, reason: releaseInputReason)
            }
            _ = await TeardownDeadline.wait(for: inputTask, until: subDeadline(within: deadline))
        }
        await stopProductivity(forSession: sessionID, revokedGrant: targetGrant, until: subDeadline(within: deadline))
        await returnWindows(of: sessionID, until: deadline)
        if let sessionID {
            let invalidateTask = Task { [virtualDisplayManager] in
                await virtualDisplayManager.invalidateOwner(sessionID)
            }
            _ = await TeardownDeadline.wait(for: invalidateTask, until: subDeadline(within: deadline))
        }
        let captureStopTask = Task { [captureCoordinator] in
            await captureCoordinator.stop(ownerID: sessionID)
        }
        _ = await TeardownDeadline.wait(for: captureStopTask, until: subDeadline(within: deadline))
        if let sessionID {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(
                ownerID: sessionID,
                deadline: deadline
            )
        }
    }

    func startInitialSurfaceForSession(
        sessionID: UUID,
        codec: VideoCodec,
        welcomeGate: WelcomeFrameGate
    ) async -> SurfaceOutcome {
        guard isHosting, activeSessionID == sessionID else {
            return SurfaceOutcome.unavailable(.captureFailed)
        }
        let opEpoch = beginSurfaceOperation()
        surfaceState.activeCodec = codec
        surfaceState.activeWelcomeGate = welcomeGate
        guard !surfaceState.isCaptureSuppressedByUserStop else {
            let stopped = SurfaceOutcome.unavailable(.captureFailed)
            applyLocalSurfaceOutcome(stopped)
            return stopped
        }
        let initialDisplayID = await listAdvertisedDisplays(for: sessionID)?.first?.id
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            return SurfaceOutcome.unavailable(.captureFailed)
        }
        let options = DisplayActivationOptions(
            displayID: initialDisplayID,
            isVirtual: false,
            aspect: nil,
            codec: codec,
            welcomeGate: welcomeGate
        )
        let result = await activateDisplaySurface(options, sessionID: sessionID)
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            if case let .success(receipt) = result {
                await cleanupSupersededSurface(
                    sessionID: sessionID,
                    streamID: receipt.streamID,
                    token: receipt.token
                )
            }
            return SurfaceOutcome.unavailable(.captureFailed)
        }
        switch result {
        case let .success(receipt):
            if let outcome = try? SurfaceOutcome(
                requestID: nil,
                surfaceRevision: receipt.token.revision,
                surface: receipt.surface
            ) {
                applyLocalSurfaceOutcome(outcome)
                return outcome
            }
        case let .failure(error):
            let unavailable = unavailableOutcome(for: error, requestID: nil, rejection: nil)
            applyLocalSurfaceOutcome(unavailable)
            return unavailable
        }
        let fallback = SurfaceOutcome.unavailable(.captureFailed)
        applyLocalSurfaceOutcome(fallback)
        return fallback
    }

    func handleSelectDisplay(
        requestID: UUID,
        displayID: UInt32,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isHosting, activeSessionID == sessionID else { return }
        let endsUserStop = surfaceState.isCaptureSuppressedByUserStop
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            let opEpoch = beginSurfaceOperation()
            let virtualID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
            let isVirtual = virtualID == displayID
            let aspect = isVirtual ? await virtualDisplayManager.activeVirtualDisplayAspect(for: sessionID) : nil
            let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
            let options = DisplayActivationOptions(
                displayID: displayID,
                isVirtual: isVirtual,
                aspect: aspect,
                codec: surfaceState.activeCodec,
                welcomeGate: gate,
                endsUserStop: endsUserStop
            )
            let result = await activateDisplaySurface(options, sessionID: sessionID)
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
            switch result {
            case let .success(receipt):
                if let outcome = try? SurfaceOutcome(
                    requestID: requestID,
                    surfaceRevision: receipt.token.revision,
                    surface: receipt.surface
                ) {
                    await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
                }
            case let .failure(error):
                await pushLatestDisplays(sessionID: sessionID, on: host)
                guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
                let rejection: SurfaceRejectionReason = switch error {
                case .displayNotFound, .noDisplaysAvailable:
                    .displayNotFound
                case .surfaceRevisionExhausted:
                    .revisionExhausted
                default:
                    .captureFailed
                }
                let outcome = unavailableOutcome(for: error, requestID: requestID, rejection: rejection)
                await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
            }
        }
    }

    func handleConfigureVirtualDisplay(
        requestID: UUID,
        request: VirtualDisplayRequest?,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard await allowVirtualDisplayRequest(requestID: requestID, sessionID: sessionID, on: host) else { return }
        guard request != nil || !showsPictureOfTheMac else {
            await endUnseenVirtualDisplay(requestID: requestID, sessionID: sessionID, on: host)
            return
        }
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            let opEpoch = beginSurfaceOperation(clearsWindowStream: false)
            let arrangement = await prepareWindows(for: request, sessionID: sessionID)
            let mutation = await performSerializedVirtualDisplayMutation(
                request: request,
                opEpoch: opEpoch,
                sessionID: sessionID
            )
            switch mutation {
            case .superseded:
                return
            case let .viewOnlyBlocked(plan):
                await publishViewOnlyRollbackOutcome(
                    plan,
                    requestID: requestID,
                    opEpoch: opEpoch,
                    sessionID: sessionID,
                    on: host
                )
            case .disabled:
                await finishDisableVirtualDisplay(
                    requestID: requestID,
                    opEpoch: opEpoch,
                    sessionID: sessionID,
                    on: host
                )
            case let .configured(resolution, hadVirtualBefore, configuredRequest):
                leaveOutOfTheBlackScreens(resolution)
                let context = VirtualDisplayApplyContext(
                    requestID: requestID,
                    request: configuredRequest,
                    hadVirtualBefore: hadVirtualBefore,
                    opEpoch: opEpoch,
                    sessionID: sessionID
                )
                await applyVirtualDisplayResolution(resolution, context: context, on: host)
                arrangeAgain(arrangement, sessionID: sessionID)
            }
        }
    }

    func handleFocusWindow(
        requestID: UUID,
        identity: WindowIdentity?,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        guard let identity else {
            let opEpoch = beginSurfaceOperation()
            let fallback = DisplayFallbackRequest(
                requestID: requestID,
                opEpoch: opEpoch,
                reason: .noDisplays,
                rejection: nil,
                sessionID: sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
            return
        }
        guard identity.catalogRevision == surfaceState.windowCatalogRevision.current,
              surfaceState.advertisedWindows[identity] != nil
        else {
            await handleListWindows(requestID: requestID, sessionID: sessionID, on: host)
            await rejectPreservingCurrentSurface(
                requestID: requestID,
                rejection: .staleWindowCatalog,
                sessionID: sessionID,
                on: host
            )
            return
        }
        let endsUserStop = surfaceState.isCaptureSuppressedByUserStop
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            let lookEpoch = surfaceState.surfaceOperationEpoch
            let liveWindows = await (try? captureCoordinator.listWindows(catalogRevision: identity.catalogRevision)) ??
                []
            guard isSurfaceOperationCurrent(lookEpoch, sessionID: sessionID) else { return }
            guard let verified = liveWindows.first(where: { $0.descriptor.identity == identity }) else {
                await handleListWindows(requestID: requestID, sessionID: sessionID, on: host)
                await rejectPreservingCurrentSurface(
                    requestID: requestID,
                    rejection: .windowUnavailable,
                    sessionID: sessionID,
                    on: host
                )
                return
            }
            await startVerifiedWindowSurface(
                WindowSurfaceActivation(
                    entry: verified,
                    requestID: requestID,
                    opEpoch: beginSurfaceOperation(clearsWindowStream: false),
                    sessionID: sessionID,
                    endsUserStop: endsUserStop
                ),
                on: host
            )
        }
    }

    func handleFocusedWindowGeometryInvalidated(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let opEpoch = beginSurfaceOperation()
        let fallback = DisplayFallbackRequest(
            requestID: nil,
            opEpoch: opEpoch,
            reason: .windowClosed,
            rejection: nil,
            sessionID: sessionID
        )
        await fallbackToAvailableDisplay(fallback, on: host)
    }

    func publishSurfaceOutcome(_ outcome: SurfaceOutcome, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let wasStoppedOnTheMac = surfaceState.isCaptureSuppressedByUserStop
        applyLocalSurfaceOutcome(outcome)
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: false)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        var syncResult = SessionInputSyncResult(inputEnabled: nil, revokedSessionID: nil, revokedGrant: nil)
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self, self.isHosting, self.activeSessionID == sessionID else {
                return
            }
            syncResult = await self.syncStableSessionInputState(for: sessionID, on: host)
        }
        await finishInlineRevokedTransfer(from: syncResult, notifyClient: activeSessionWelcomeSent)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        await sendOwedOutcome(before: outcome, sessionID: sessionID, on: host)
        await sendControl(.surfaceChanged(outcome), sessionID: sessionID, on: host)
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        if outcome.surfaceRevision > 0 {
            startOwedBlackScreens(sessionID: sessionID, on: host)
        }
        await publishAdvertisedInputPolicyIfChanged(forSession: sessionID, on: host)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        if wasStoppedOnTheMac {
            await reconcileStreamsBesideThePicture(sessionID: sessionID, on: host)
        }
        productivity.textFocus.silentReads = 0
        textFocusMayHaveChanged(sessionID: sessionID, on: host)
    }

    func sendControl(_ message: ControlMessage, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        try? await host.sendFrame(frame, forSession: sessionID)
    }
}
