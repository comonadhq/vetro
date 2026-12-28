import Foundation
import WidgetKit

extension WorkspaceStore {
    nonisolated static func defaultReloadWidgetTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    nonisolated static func resolveWidgetTimelineReloader(
        override: (@Sendable () -> Void)?,
        enableBonjour: Bool
    ) -> @Sendable () -> Void {
        if let override {
            return override
        }
        if enableBonjour {
            return { defaultReloadWidgetTimelines() }
        }
        return {}
    }

    func registerForOSSurfaceLaunches() {
        WidgetSnapshotStoreRegistry.setOverride(widgetSnapshotStore)
        let buffered = OSSurfaceLaunchDispatch.registerHandler { [weak self] target, source in
            guard let self else {
                return
            }
            _ = self.submitSurfaceLaunchNonBlocking(target: target, source: source)
        }
        if let buffered {
            _ = submitSurfaceLaunchNonBlocking(target: buffered.target, source: buffered.source)
        }
        let bufferedPower = OSSurfacePowerDispatch.registerHandler { [weak self] request in
            guard let self else {
                return .failed(.hostNotReady)
            }
            return await self.handleOSSurfacePowerRequest(request)
        }
        if let bufferedPower {
            skipStart()
            pendingControlCenterPowerRequest = PendingControlCenterPowerRequest(
                request: bufferedPower,
                lockGeneration: faceIDLockController.lockGeneration
            )
            drainPendingControlCenterPowerRequestIfReady()
        }
        OSSurfaceStatusDispatch.registerHandler { [weak self] hostID in
            await self?.refreshHostStatus(hostID: hostID)
        }
        OSSurfaceWakeDispatch.registerHandler { [weak self] hostID in
            guard let self else {
                return .failed(.cancelled)
            }
            return await self.handleOSSurfaceWakeRequest(hostID: hostID)
        }
    }

    func unregisterForOSSurfaceLaunches() {
        _ = OSSurfaceLaunchDispatch.registerHandler(nil)
        _ = OSSurfacePowerDispatch.registerHandler(nil)
        OSSurfaceWakeDispatch.registerHandler(nil)
        OSSurfaceStatusDispatch.registerHandler(nil)
        cancelAllPendingPowerActionsForLock()
        WidgetSnapshotStoreRegistry.setOverride(nil)
    }

    func reconcileWidgetSnapshotsOnStartup() async {
        await syncWidgetSnapshotsSerialized()
    }

    func syncWidgetSnapshotsSerialized() async {
        let store = widgetSnapshotStore
        let reload = onReloadWidgetTimelines
        let hostStore = hostStore
        let groupStore = groupStore
        let clock = clock
        await enqueueHostKeychainOperation { () async in
            await WidgetSnapshotWriteCoordinator.shared.enqueue {
                let hosts: [PairedHostRecord]
                do {
                    hosts = try await hostStore.loadHosts()
                } catch {
                    return
                }
                let groups = await (try? groupStore.loadGroups()) ?? []
                let now = clock()
                let existingByID = Dictionary(
                    store.loadRecovering().hosts.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                let hostSnapshots = WidgetSnapshotPayloadBuilder.buildHostSnapshots(
                    hosts: hosts,
                    groups: groups,
                    existingByID: existingByID,
                    now: now
                )
                let groupSnapshots = WidgetSnapshotPayloadBuilder.buildGroupSnapshots(
                    groups: groups,
                    hostSnapshots: hostSnapshots,
                    now: now
                )
                let bounded = WidgetSnapshotPayload.boundedForStorage(
                    hosts: hostSnapshots,
                    groups: groupSnapshots,
                    nowUnixSeconds: now
                )
                let statusStore = WidgetMacStatusStore(backend: store.backend)
                for removedID in Set(existingByID.keys).subtracting(hostSnapshots.map(\.id)) {
                    try? statusStore.remove(removedID)
                }
                do {
                    try store.save(bounded)
                    reload()
                } catch {
                    return
                }
            }
        }
    }

    @discardableResult
    func submitSurfaceLaunchNonBlocking(
        target: WidgetLaunchTarget,
        source: OSSurfaceLaunchSource
    ) -> OSSurfaceLaunchDecision {
        rememberRequestedCleanup(target)
        let decision = surfaceLaunchCoordinator.queueSurfaceLaunch(
            target: target,
            source: source,
            isPairing: operationState == .pairing
        )
        switch decision {
        case let .deferredUntilReady(request):
            cancelSupersededInFlightDialIfNeeded(
                beforeSequence: request.sequence,
                reason: "Replaced by newer launch request."
            )
        case let .readyToExecute(request):
            cancelSupersededInFlightDialIfNeeded(
                beforeSequence: request.sequence,
                reason: "Replaced by newer launch request."
            )
            startDrainingSurfaceLaunchQueueIfNeeded()
        case .deduplicated, .refusedWhilePairing:
            break
        }
        return decision
    }

    func handleOpenedURL(_ url: URL) async {
        guard WidgetLaunchRoute.isPairingAddress(url) else {
            await handleIncomingSurfaceURL(url)
            return
        }
        if !connectionState.isConnected, pairingEntry == nil {
            pairingEntry = PairingEntry()
        }
    }

    @discardableResult
    func handleIncomingSurfaceURL(_ url: URL) async -> OSSurfaceLaunchOutcome {
        do {
            let target = try WidgetLaunchRoute.parseLaunchURL(url)
            return await handleIncomingSurfaceTarget(target, source: .widgetURL)
        } catch {
            surfaceLaunchCoordinator.recordInvalidURL(error)
            lastErrorMessage = "This link opens no Mac. Open Vetro and tap a Mac."
            return .invalidURL(error)
        }
    }

    @discardableResult
    func handleIncomingSurfaceTarget(
        _ target: WidgetLaunchTarget,
        source: OSSurfaceLaunchSource
    ) async -> OSSurfaceLaunchOutcome {
        rememberRequestedCleanup(target)
        let decision = surfaceLaunchCoordinator.queueSurfaceLaunch(
            target: target,
            source: source,
            isPairing: operationState == .pairing
        )
        switch decision {
        case .refusedWhilePairing:
            lastErrorMessage = "A pairing is open. Finish it, then try again."
            return .refusedWhilePairing
        case let .deferredUntilReady(request):
            cancelSupersededInFlightDialIfNeeded(
                beforeSequence: request.sequence,
                reason: "Replaced by newer launch request."
            )
            return .deferred(request)
        case let .deduplicated(request):
            if surfaceLaunchCoordinator.inFlightRequest == request {
                await waitForSurfaceLaunchOutcome(sequence: request.sequence)
                return surfaceLaunchCoordinator.outcome(for: request.sequence) ?? .cancelled
            }
            if surfaceLaunchCoordinator.awaitingWelcomeRequest == request {
                if isSceneActive, !faceIDLockController.shouldBlockVideoFrames {
                    triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false)
                }
                return surfaceLaunchCoordinator.outcome(for: request.sequence) ?? .deferred(request)
            }
            return .deferred(request)
        case let .readyToExecute(request):
            cancelSupersededInFlightDialIfNeeded(
                beforeSequence: request.sequence,
                reason: "Replaced by newer launch request."
            )
            startDrainingSurfaceLaunchQueueIfNeeded()
            await waitForSurfaceLaunchOutcome(sequence: request.sequence)
            return surfaceLaunchCoordinator.outcome(for: request.sequence) ?? .cancelled
        }
    }

    func markSurfaceLaunchHydratedAndDrainIfReady() {
        let shouldDrain = surfaceLaunchCoordinator.markHydrated()
        if shouldDrain {
            startDrainingSurfaceLaunchQueueIfNeeded()
        }
    }

    func reconcileSurfaceLaunchLifecycle(didEnterBackground: Bool) {
        if didEnterBackground { alerts.forgetTap() }
        if !didEnterBackground, isSceneActive, !faceIDLockController.shouldBlockVideoFrames, alerts.pendingTap != nil {
            Task { await retryAlertTap() }
        }
        let transition = surfaceLaunchCoordinator.reconcileLifecycle(
            isBlockedForPrivacy: faceIDLockController.shouldBlockVideoFrames,
            isSceneActive: isSceneActive,
            lockGeneration: faceIDLockController.lockGeneration,
            didEnterBackground: didEnterBackground
        )
        if transition.shouldCancelActiveDial {
            let stoppedMac = pendingConnectAttempt?.hostName
            cancelSurfaceLaunchDialSynchronously(reason: "Cancelled launch for privacy lock.")
            if let stoppedMac {
                lastErrorMessage = connectStoppedMessage(stoppedMac)
            }
        } else if transition.shouldDrainPending {
            startDrainingSurfaceLaunchQueueIfNeeded()
        }
        if faceIDLockController.isLocked {
            cancelActivePowerActionTasks()
            cancelPendingWake()
            cancelActiveWakeIntentTasks()
            if didEnterBackground
                || pendingControlCenterPowerRequest?.lockGeneration != faceIDLockController.lockGeneration {
                clearPendingControlCenterPowerRequest()
            }
        } else if didEnterBackground {
            clearPendingControlCenterPowerRequest()
            cancelPendingWake()
        } else {
            drainPendingControlCenterPowerRequestIfReady()
        }
    }

    func handleSurfaceLaunchBiometricOutcome(unlocked: Bool) {
        if unlocked {
            reconcileSurfaceLaunchLifecycle(didEnterBackground: false)
            return
        }
        if faceIDLockController.lastAuthOutcome == .cancelled {
            alerts.forgetTap()
            cancelAllPendingPowerActionsForLock()
            if !start.hasOpened {
                skipStart()
            }
            let hadWork = surfaceLaunchCoordinator.handleBiometricAuthCancelled()
            if hadWork || inFlightSurfaceLaunchToken != nil || activeConnectToken != nil {
                cancelSurfaceLaunchDialSynchronously(reason: "Face ID unlock was cancelled.")
            }
        }
    }

    func triggerSurfaceLaunchSheetDismissal(
        keepsPlanPage: Bool,
        keepsCleanup: Bool = false,
        keepsPhotos: Bool = false
    ) {
        surfaceLaunchSheetDismissal = SurfaceLaunchSheetDismissal(
            epoch: surfaceLaunchSheetDismissal.epoch &+ 1,
            keepsPlanPage: keepsPlanPage,
            keepsCleanup: keepsCleanup,
            keepsPhotos: keepsPhotos
        )
    }

    func clearInFlightSurfaceLaunchToken(ifMatching token: UUID) {
        guard let bound = inFlightSurfaceLaunchToken, bound.token == token else {
            return
        }
        inFlightSurfaceLaunchToken = nil
        surfaceLaunchCoordinator.clearAwaitingWelcome(sequence: bound.sequence)
    }

    @discardableResult
    func cancelPendingConnectSynchronously(token: UUID, reason: String) -> Task<Void, Never>? {
        guard activeConnectToken == token else {
            return nil
        }
        activeConnectToken = nil
        dropWantedPlace(of: token)
        if let launch = inFlightSurfaceLaunchToken, launch.token == token {
            surfaceLaunchCoordinator.cancelInFlight(sequence: launch.sequence)
        }
        clearInFlightSurfaceLaunchToken(ifMatching: token)
        pendingConnectAttempt = nil
        if operationState == .connecting {
            operationState = .idle
        }
        activeConnectDialTask?.cancel()
        activeConnectDialTask = nil
        guard activeSessionToken == token else {
            return nil
        }
        if connectionState.isConnected {
            return Task { @MainActor [weak self] in
                guard let self, self.activeSessionToken == token else {
                    return
                }
                await self.disconnect(reason: reason)
            }
        }
        cancelFailover()
        resetLocalInputStateForSessionEnd()
        connectionState = .disconnected
        return retireActiveSessionSynchronously(reason: reason)
    }

    func isSurfaceLaunchStillAllowed(
        _ request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) -> Bool {
        isSceneActive
            && !faceIDLockController.shouldBlockVideoFrames
            && surfaceLaunchCoordinator.isRequestStillCurrent(request, cancelEpoch: cancelEpoch)
    }

    private func waitForSurfaceLaunchOutcome(sequence: UInt64) async {
        while surfaceLaunchCoordinator.outcome(for: sequence) == nil,
              let drainTask = surfaceLaunchDrainTask {
            await drainTask.value
        }
    }

    private func cancelSupersededInFlightDialIfNeeded(beforeSequence: UInt64, reason: String) {
        guard let bound = inFlightSurfaceLaunchToken, bound.sequence < beforeSequence else {
            return
        }
        if cancelPendingConnectSynchronously(token: bound.token, reason: reason) == nil {
            clearInFlightSurfaceLaunchToken(ifMatching: bound.token)
        }
    }

    private func cancelSurfaceLaunchDialSynchronously(reason: String) {
        surfaceLaunchDrainTask?.cancel()
        let targetToken = inFlightSurfaceLaunchToken?.token ?? activeConnectToken
        if let bound = inFlightSurfaceLaunchToken {
            clearInFlightSurfaceLaunchToken(ifMatching: bound.token)
        }
        if let token = targetToken {
            _ = cancelPendingConnectSynchronously(token: token, reason: reason)
        }
    }

    private func startDrainingSurfaceLaunchQueueIfNeeded() {
        guard surfaceLaunchDrainTask == nil else {
            return
        }
        surfaceLaunchDrainID &+= 1
        let drainID = surfaceLaunchDrainID
        surfaceLaunchDrainTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            defer {
                if self.surfaceLaunchDrainID == drainID {
                    self.surfaceLaunchDrainTask = nil
                    if self.surfaceLaunchCoordinator.hasReadyPendingRequest {
                        self.startDrainingSurfaceLaunchQueueIfNeeded()
                    }
                }
            }
            await self.drainSurfaceLaunchQueue()
        }
    }

    private func drainSurfaceLaunchQueue() async {
        while !Task.isCancelled, let claimed = surfaceLaunchCoordinator.claimNextReadyRequest() {
            if claimed.request.source != .start {
                skipStart()
            }
            let outcome = await executeClaimedSurfaceLaunch(
                claimed.request,
                cancelEpoch: claimed.cancelEpoch
            )
            let isAwaitingWelcome = inFlightSurfaceLaunchToken?.sequence == claimed.request.sequence
                && inFlightSurfaceLaunchToken?.token == activeConnectToken
            let hasMore = surfaceLaunchCoordinator.finishRequest(
                claimed.request,
                cancelEpoch: claimed.cancelEpoch,
                outcome: outcome,
                isAwaitingWelcome: isAwaitingWelcome
            )
            if !hasMore {
                break
            }
        }
    }
}

private enum WidgetSnapshotPayloadBuilder {
    static func buildHostSnapshots(
        hosts: [PairedHostRecord],
        groups: [DeviceGroup],
        existingByID: [UUID: WidgetHostSnapshot],
        now: Int64
    ) -> [WidgetHostSnapshot] {
        let groupNameByID = Dictionary(
            groups.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        return hosts.map { record in
            let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
            let parsedGroupID = record.groupID.flatMap(UUID.init(uuidString:))
            let groupName = record.groupID.flatMap { groupNameByID[$0] }
            let existing = existingByID[hostID]
            let powerState = existing?.powerState ?? .unknown
            let powerUpdatedAt = existing?.effectivePowerStateUpdatedAtUnixSeconds
            return WidgetHostSnapshot(
                id: hostID,
                displayName: record.hostName,
                groupID: parsedGroupID,
                groupName: groupName,
                powerState: powerState,
                lastConnectedAtUnixSeconds: record.lastConnectedAtUnixSeconds,
                updatedAtUnixSeconds: now,
                powerStateUpdatedAtUnixSeconds: powerUpdatedAt,
                kind: MacDeviceKind.resolve(for: record)
            )
        }
    }

    static func buildGroupSnapshots(
        groups: [DeviceGroup],
        hostSnapshots: [WidgetHostSnapshot],
        now: Int64
    ) -> [WidgetGroupSnapshot] {
        var seenGroupUUIDs: Set<UUID> = []
        return groups.compactMap { group in
            guard let uuid = UUID(uuidString: group.id),
                  seenGroupUUIDs.insert(uuid).inserted
            else {
                return nil
            }
            let count = hostSnapshots.count { $0.groupID == uuid }
            return WidgetGroupSnapshot(
                id: uuid,
                name: group.name,
                hostCount: count,
                updatedAtUnixSeconds: now
            )
        }
    }
}
