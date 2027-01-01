import Foundation

private enum SurfaceKeychainStoreKind: Sendable {
    case hosts
    case groups
}

private struct SurfaceKeychainReadFailure: Error, Sendable {
    let storeKind: SurfaceKeychainStoreKind
    let error: ClientKeychainError
}

extension WorkspaceStore {
    func executeClaimedSurfaceLaunch(
        _ request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        guard isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
            return .cancelled
        }
        guard operationState != .pairing else {
            lastErrorMessage = "A pairing is open. Finish it, then try again."
            return .refusedWhilePairing
        }
        switch request.target {
        case let .host(hostUUID):
            return await resolveAndExecuteHostSurfaceLaunch(
                hostUUID: hostUUID,
                request: request,
                cancelEpoch: cancelEpoch
            )
        case let .group(groupUUID):
            return await resolveAndExecuteGroupSurfaceLaunch(
                groupUUID: groupUUID,
                request: request,
                cancelEpoch: cancelEpoch
            )
        case let .freeUpSpace(hostUUID):
            let outcome = await resolveAndExecuteHostSurfaceLaunch(
                hostUUID: hostUUID,
                request: request,
                cancelEpoch: cancelEpoch
            )
            await finishRequestedCleanup(hostID: hostUUID, outcome: outcome)
            return outcome
        }
    }

    func rememberRequestedCleanup(_ target: WidgetLaunchTarget) {
        productivity.requestedCleanupHostID = if case let .freeUpSpace(hostID) = target { hostID } else { nil }
    }

    private func finishRequestedCleanup(hostID: UUID, outcome: OSSurfaceLaunchOutcome) async {
        switch outcome {
        case .alreadyConnected:
            await openRequestedCleanup()
        case .startedConnect, .deferred:
            break
        default:
            if productivity.requestedCleanupHostID == hostID {
                productivity.requestedCleanupHostID = nil
            }
        }
    }

    func openRequestedCleanup() async {
        guard let requested = productivity.requestedCleanupHostID,
              let publicKeyHex = activeConnectedHostPublicKeyHex,
              WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex) == requested
        else {
            return
        }
        productivity.requestedCleanupHostID = nil
        guard canControlHostCare, !isMacLocked else {
            showInputBlockNotice()
            return
        }
        await closeOpenCareSheet()
        await openFreeUpSpace()
    }

    private func resolveAndExecuteHostSurfaceLaunch(
        hostUUID: UUID,
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        let hostsResult = await readLiveHostsSerialized()
        guard isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
            return .cancelled
        }
        guard operationState != .pairing else {
            lastErrorMessage = "A pairing is open. Finish it, then try again."
            return .refusedWhilePairing
        }
        switch hostsResult {
        case let .success(liveHosts):
            pairedHosts = liveHosts
            return await executeHostSurfaceLaunch(
                hostUUID: hostUUID,
                liveHosts: liveHosts,
                request: request,
                cancelEpoch: cancelEpoch
            )
        case let .failure(failure):
            return handleSurfaceKeychainReadFailure(failure)
        }
    }

    private func resolveAndExecuteGroupSurfaceLaunch(
        groupUUID: UUID,
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        let snapshotResult = await readLiveHostsAndGroupsSerialized()
        guard isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
            return .cancelled
        }
        guard operationState != .pairing else {
            lastErrorMessage = "A pairing is open. Finish it, then try again."
            return .refusedWhilePairing
        }
        switch snapshotResult {
        case let .success(snapshot):
            pairedHosts = snapshot.hosts
            deviceGroups = snapshot.groups
            return await executeGroupSurfaceLaunch(
                groupUUID: groupUUID,
                liveHosts: snapshot.hosts,
                liveGroups: snapshot.groups,
                request: request,
                cancelEpoch: cancelEpoch
            )
        case let .failure(failure):
            return handleSurfaceKeychainReadFailure(failure)
        }
    }

    private func readLiveHostsSerialized() async -> Result<[PairedHostRecord], SurfaceKeychainReadFailure> {
        await enqueueHostKeychainOperation { () async in
            do {
                let hosts = try await self.hostStore.loadHosts()
                return .success(hosts)
            } catch {
                let keychainError = (error as? ClientKeychainError) ?? .readFailed(String(describing: error))
                return .failure(SurfaceKeychainReadFailure(storeKind: .hosts, error: keychainError))
            }
        }
    }

    private func readLiveHostsAndGroupsSerialized() async -> Result<
        (hosts: [PairedHostRecord], groups: [DeviceGroup]),
        SurfaceKeychainReadFailure
    > {
        await enqueueHostKeychainOperation { () async in
            let hosts: [PairedHostRecord]
            do {
                hosts = try await self.hostStore.loadHosts()
            } catch {
                let keychainError = (error as? ClientKeychainError) ?? .readFailed(String(describing: error))
                return .failure(SurfaceKeychainReadFailure(storeKind: .hosts, error: keychainError))
            }
            do {
                let groups = try await self.groupStore.loadGroups()
                return .success((hosts, groups))
            } catch {
                let keychainError = (error as? ClientKeychainError) ?? .readFailed(String(describing: error))
                return .failure(SurfaceKeychainReadFailure(storeKind: .groups, error: keychainError))
            }
        }
    }

    private func handleSurfaceKeychainReadFailure(
        _ failure: SurfaceKeychainReadFailure
    ) -> OSSurfaceLaunchOutcome {
        noteSupportDetail(failure.error)
        if case .decodingFailed = failure.error {
            lastErrorMessage = switch failure.storeKind {
            case .hosts: SavedDataProblem.ofMacs(failure.error)
            case .groups: SavedDataProblem.ofGroups(failure.error)
            }
            return .connectFailed(String(describing: failure.error))
        }
        lastErrorMessage = "This device is locked. Unlock it, then try again."
        return .keychainLocked
    }

    private func executeHostSurfaceLaunch(
        hostUUID: UUID,
        liveHosts: [PairedHostRecord],
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        guard let host = liveHosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostUUID
        }) else {
            lastErrorMessage = "This Mac is not paired now. Pair it again."
            await syncWidgetSnapshotsSerialized()
            return .hostNotFound(hostUUID)
        }
        guard isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
            return .cancelled
        }
        guard operationState != .pairing else {
            lastErrorMessage = "A pairing is open. Finish it, then try again."
            return .refusedWhilePairing
        }
        if request.source == .start {
            guard canStartOpen else {
                return .cancelled
            }
        } else {
            triggerSurfaceLaunchSheetDismissal(
                keepsPlanPage: false,
                keepsCleanup: request.target == .freeUpSpace(hostUUID)
            )
        }
        if connectionState.isConnected, activeConnectedHostPublicKeyHex == host.publicKeyHex {
            return .alreadyConnected(hostID: hostUUID)
        }
        return await dialHostSurfaceLaunch(
            host: host,
            hostUUID: hostUUID,
            request: request,
            cancelEpoch: cancelEpoch
        )
    }

    private func dialHostSurfaceLaunch(
        host: PairedHostRecord,
        hostUUID: UUID,
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        let requestToken = UUID()
        inFlightSurfaceLaunchToken = PendingSurfaceConnect(
            sequence: request.sequence,
            token: requestToken,
            cancelEpoch: cancelEpoch
        )
        var handedOffPendingWelcome = false
        defer {
            if !handedOffPendingWelcome, inFlightSurfaceLaunchToken?.sequence == request.sequence {
                inFlightSurfaceLaunchToken = nil
            }
        }
        await waitForRoute(to: host)
        guard inFlightSurfaceLaunchToken?.token == requestToken,
              isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch),
              request.source != .start || canStartOpen
        else {
            return .cancelled
        }
        do {
            try await connect(to: host, replacePendingConnect: true, connectToken: requestToken)
            let awaitingWelcome = activeConnectToken == requestToken && activeSessionToken == requestToken
            let connected = connectionState.isConnected && activeSessionToken == requestToken
            guard awaitingWelcome || connected, isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
                await rollbackSupersededHostSurfaceLaunch(token: requestToken)
                return .cancelled
            }
            handedOffPendingWelcome = awaitingWelcome
            return .startedConnect(hostID: hostUUID)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return classifyHostSurfaceConnectFailure(error, host: host, request: request, cancelEpoch: cancelEpoch)
        }
    }

    private func rollbackSupersededHostSurfaceLaunch(token: UUID) async {
        if activeConnectToken == token {
            await cancelPendingConnect(token: token, reason: "Launch superseded or locked.")
        } else if activeSessionToken == token {
            await disconnect(reason: "Launch superseded or locked.")
        }
    }

    private func classifyHostSurfaceConnectFailure(
        _ error: Error,
        host _: PairedHostRecord,
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) -> OSSurfaceLaunchOutcome {
        guard isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch) else {
            return .cancelled
        }
        if let pairingError = error as? ClientPairingError {
            if pairingError == .needsPlan {
                return .needsPlan
            }
            if endedSession == nil, !failoverStatus.isVisible {
                lastErrorMessage = pairingError.userMessage
            }
            return .connectFailed(String(localized: pairingError.userMessage))
        }
        return .connectFailed(error.localizedDescription)
    }

    private func executeGroupSurfaceLaunch(
        groupUUID: UUID,
        liveHosts: [PairedHostRecord],
        liveGroups: [DeviceGroup],
        request: OSSurfaceLaunchRequest,
        cancelEpoch: UInt64
    ) async -> OSSurfaceLaunchOutcome {
        guard let group = liveGroups.first(where: { UUID(uuidString: $0.id) == groupUUID }) else {
            lastErrorMessage = "This group does not exist now. Choose another group."
            await syncWidgetSnapshotsSerialized()
            return .groupNotFound(groupUUID)
        }
        let matchingHosts = liveHosts.filter { $0.groupID == group.id }
        if matchingHosts.isEmpty {
            lastErrorMessage = "This group has no Mac. Add one in Mac Details."
            return .groupEmpty(groupUUID)
        }
        if matchingHosts.count == 1, let singleHost = matchingHosts.first {
            let hostUUID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: singleHost.publicKeyHex)
            return await executeHostSurfaceLaunch(
                hostUUID: hostUUID,
                liveHosts: liveHosts,
                request: request,
                cancelEpoch: cancelEpoch
            )
        }
        triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false)
        if connectionState.isConnected || operationState == .connecting {
            await disconnect(reason: "Opening Device Group lobby")
        }
        guard operationState != .pairing,
              isSurfaceLaunchStillAllowed(request, cancelEpoch: cancelEpoch)
        else {
            return .cancelled
        }
        releasePlace()
        selectedGroupID = group.id
        firstScreen.chosenMac = lastUsedMac(inGroupID: group.id)?.publicKeyHex
        return .filteredLobbyToGroup(groupID: groupUUID, matchingHostCount: matchingHosts.count)
    }
}
