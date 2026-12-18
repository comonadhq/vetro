import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore

extension WorkspaceStore {
    func handleOSSurfacePowerRequest(_ request: OSSurfacePowerRequest) async -> OSSurfacePowerExecutionResult {
        if request.source == .controlCenter {
            if faceIDLockController.isLocked || !isSceneActive {
                pendingControlCenterPowerRequest = request
                return .deferred
            }
            pendingControlCenterPowerRequest = nil
        }
        return await executeOSSurfacePowerRequest(request)
    }

    func drainPendingControlCenterPowerRequestIfReady() {
        guard !faceIDLockController.isLocked,
              isSceneActive,
              let request = pendingControlCenterPowerRequest,
              controlCenterPowerTask == nil
        else {
            return
        }
        pendingControlCenterPowerRequest = nil
        controlCenterPowerTask = Task { @MainActor [weak self] in
            defer {
                self?.controlCenterPowerTask = nil
                self?.drainPendingControlCenterPowerRequestIfReady()
            }
            guard let self else {
                return
            }
            _ = await self.executeOSSurfacePowerRequest(request)
        }
    }

    func clearPendingControlCenterPowerRequest() {
        pendingControlCenterPowerRequest = nil
        controlCenterPowerTask?.cancel()
        controlCenterPowerTask = nil
    }

    func cancelAllPendingPowerActionsForLock() {
        clearPendingControlCenterPowerRequest()
        let running = activePowerActionTasks
        activePowerActionTasks.removeAll()
        for task in running.values {
            task.cancel()
        }
    }

    func handleProtectedDataWillBecomeUnavailable() {
        cancelAllPendingPowerActionsForLock()
    }

    func recordWidgetHostPowerState(
        forHostPublicKeyHex publicKeyHex: String,
        powerState: WidgetHostPowerState
    ) {
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
        let now = clock()
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await self.updateWidgetHostPowerStateSerialized(
                hostID: hostID,
                powerState: powerState,
                nowUnixSeconds: now
            )
        }
    }

    func updateWidgetHostPowerStateSerialized(
        hostID: UUID,
        powerState: WidgetHostPowerState,
        nowUnixSeconds: Int64
    ) async {
        let store = widgetSnapshotStore
        let reload = onReloadWidgetTimelines
        await enqueueHostKeychainOperation { () async in
            let liveHosts: [PairedHostRecord]
            do {
                liveHosts = try await self.hostStore.loadHosts()
            } catch {
                return
            }
            guard liveHosts.contains(where: {
                WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
            }) else {
                try? store.removeHost(id: hostID, nowUnixSeconds: nowUnixSeconds)
                reload()
                return
            }
            do {
                try store.updatePowerStateSnapshot(
                    hostID: hostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds
                )
                reload()
            } catch {
                return
            }
        }
    }

    private func executeOSSurfacePowerRequest(
        _ request: OSSurfacePowerRequest
    ) async -> OSSurfacePowerExecutionResult {
        let taskID = UUID()
        let task = Task<OSSurfacePowerExecutionResult, Never> { @MainActor [weak self] in
            guard let self else {
                return .failed(.hostNotReady)
            }
            let coordinator = self.makeOSSurfacePowerCoordinator()
            return await coordinator.runPowerIntent(
                hostID: request.hostID,
                action: request.action.powerActionKind,
                source: request.source
            )
        }
        activePowerActionTasks[taskID] = task
        let result = await task.value
        activePowerActionTasks.removeValue(forKey: taskID)
        let fallbackName = pairedHosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == request.hostID
        })?.hostName ?? "Host"
        let notice = OSSurfacePowerDialogCopy.message(
            for: result,
            action: request.action,
            hostName: fallbackName
        )
        productivity.lastPowerActionNotice = notice
        if case .failed = result {
            lastErrorMessage = notice
        }
        return result
    }

    private func makeOSSurfacePowerCoordinator() -> OSSurfacePowerCoordinator {
        OSSurfacePowerCoordinator(
            authorizationState: { [weak self] in
                await MainActor.run {
                    guard let self else {
                        return PowerAuthorizationState(
                            isAppLocked: true,
                            lockGeneration: 0,
                            isProtectedDataAvailable: false
                        )
                    }
                    return PowerAuthorizationState(
                        isAppLocked: self.faceIDLockController.isLocked,
                        lockGeneration: self.faceIDLockController.lockGeneration,
                        isProtectedDataAvailable: self.isProtectedDataAvailable()
                    )
                }
            },
            isPairing: { [weak self] in
                await MainActor.run { self?.operationState == .pairing }
            },
            loadHosts: { [weak self] in
                guard let self else {
                    throw ClientKeychainError.readFailed("WorkspaceStore unavailable")
                }
                return try await self.loadLiveHostsForPowerIntent()
            },
            loadIdentityKey: { [weak self] in
                guard let self else {
                    throw ClientKeychainError.readFailed("WorkspaceStore unavailable")
                }
                return try await MainActor.run { try self.identityStore.loadExistingStaticKey() }
            },
            isHostFullControl: { [weak self] host, allHosts in
                guard let self else { return false }
                let needsCheck = await MainActor.run {
                    self.pairedHosts = allHosts
                    return self.entitlementAdapter.entitlementMode.requiresSubscriptionCheck
                }
                if needsCheck {
                    await self.refreshEntitlement()
                }
                return await MainActor.run {
                    self.effectiveEntitlement().accessLevel(for: host, in: allHosts) == .fullControl
                }
            },
            sendPowerAction: { [weak self] action, record, _, hostPublicKey, clientKey, canSendPowerFrame in
                guard let self else {
                    return .unreachable(.connectionClosedBeforeHandshake)
                }
                return await self.dispatchShortPowerAction(
                    action: action,
                    record: record,
                    hostPublicKey: hostPublicKey,
                    clientKey: clientKey,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            updatePowerStateSnapshot: { [weak self] hostID, powerState, nowUnixSeconds in
                await self?.updateWidgetHostPowerStateSerialized(
                    hostID: hostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds
                )
            },
            clock: clock,
            onHostMissing: { [weak self] in
                await self?.syncWidgetSnapshotsSerialized()
            }
        )
    }

    private func loadLiveHostsForPowerIntent() async throws -> [PairedHostRecord] {
        let result: Result<[PairedHostRecord], any Error> = await enqueueHostKeychainOperation { () async in
            do {
                let hosts = try await self.hostStore.loadHosts()
                return .success(hosts)
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    private func dispatchShortPowerAction(
        action: PowerActionKind,
        record: PairedHostRecord,
        hostPublicKey: NoisePublicKey,
        clientKey: NoisePrivateKey,
        canSendPowerFrame: @escaping @Sendable () async -> Bool
    ) async -> ShortPowerActionOutcome {
        let suppressedToken = prepareSleepFailoverSuppressionIfNeeded(
            action: action,
            hostPublicKeyHex: record.publicKeyHex
        )
        let dials = makeTailnetDials()
        let leaseAcquired = PowerLeaseFlag()

        let client = makeShortPowerActionClient(
            identityKey: clientKey,
            dials: dials,
            leaseAcquired: leaseAcquired
        )
        let allowance = liveHostAllowance(forHostPublicKeyHex: record.publicKeyHex)
        let outcome = await client.sendPowerAction(
            action,
            routes: record.parsedRoutes,
            hostPublicKey: hostPublicKey,
            hostAllowance: allowance,
            canSendPowerFrame: canSendPowerFrame
        )
        let shouldReleaseLease = leaseAcquired.takeIfAcquired()
        await Task { @MainActor [weak self] in
            await dials.end()
            if shouldReleaseLease {
                await self?.endBackgroundTailnetPowerLease()
            }
        }.value
        if suppressedToken != nil, case let .completed(result, _) = outcome, result.status == .done {
            return outcome
        }
        if let suppressedToken, productivity.suppressAutoFailoverForSleepToken == suppressedToken {
            productivity.suppressAutoFailoverForSleepToken = nil
        }
        return outcome
    }

    private func prepareSleepFailoverSuppressionIfNeeded(
        action: PowerActionKind,
        hostPublicKeyHex: String
    ) -> UUID? {
        guard action == .sleep,
              connectionState.isConnected,
              activeConnectedHostPublicKeyHex == hostPublicKeyHex
        else {
            return nil
        }
        let token = activeSessionToken
        productivity.suppressAutoFailoverForSleepToken = token
        cancelFailover()
        return token
    }

    private func makeShortPowerActionClient(
        identityKey: NoisePrivateKey,
        dials: TailnetDialScope,
        leaseAcquired: PowerLeaseFlag
    ) -> ShortPowerActionClient {
        let authStore = cloudflareAuthStore
        let authProvider: ShortPowerActionClient.CloudflareAuthProvider = { route in
            if case let .cloudflareNamedTunnel(hostname) = route {
                return await authStore.auth(forHostname: hostname)
            }
            return .none
        }
        let quicSender = shortPowerQUICSenderOverride ?? makeDefaultShortPowerQUICSender(identityKey: identityKey)
        let dualWSSSender = shortPowerDualWSSSenderOverride
            ?? makeDefaultShortPowerDualWSSSender(identityKey: identityKey)
        return ShortPowerActionClient(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { [weak self] route in
                if let self {
                    let ready = await self.prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: leaseAcquired)
                    guard ready else {
                        return nil
                    }
                }
                return await dials.dialEndpoint(for: route)
            },
            cloudflareAuthProvider: authProvider,
            sendQUIC: quicSender,
            sendDualWSS: dualWSSSender
        )
    }

    private func prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: PowerLeaseFlag) async -> Bool {
        if tailnetPresence == .background, leaseAcquired.claimFirstAttempt() {
            let started = await beginBackgroundTailnetPowerLease()
            if !started {
                leaseAcquired.clear()
                return false
            }
        }
        if leaseAcquired.isAcquired {
            return await waitForTailnetRunningForPowerIntent()
        }
        return true
    }

    private func makeDefaultShortPowerQUICSender(
        identityKey: NoisePrivateKey
    ) -> ShortPowerActionClient.QUICPowerActionSender {
        { request, host, port throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: identityKey)
            return try await transport.sendPowerAction(
                request.action,
                requestID: request.requestID,
                host: host,
                port: port,
                hostPublicKey: request.hostPublicKey,
                timeoutSeconds: request.timeoutSeconds,
                canSendPowerFrame: request.canSendPowerFrame
            )
        }
    }

    private func makeDefaultShortPowerDualWSSSender(
        identityKey: NoisePrivateKey
    ) -> ShortPowerActionClient.DualWSSPowerActionSender {
        let resolver = dualWSSEndpointResolver
        return { request, route, auth throws(NetworkAdapterError) in
            let endpoint = try resolver(route, auth)
            let client = ClientDualWebSocketTransport(clientStaticKey: identityKey)
            return try await client.sendPowerAction(
                request.action,
                requestID: request.requestID,
                endpoint: endpoint,
                hostPublicKey: request.hostPublicKey,
                timeoutSeconds: request.timeoutSeconds,
                canSendPowerFrame: request.canSendPowerFrame
            )
        }
    }
}

private final class PowerLeaseFlag: Sendable {
    private let acquired = Mutex(false)

    var isAcquired: Bool {
        acquired.withLock { $0 }
    }

    func claimFirstAttempt() -> Bool {
        acquired.withLock { current in
            guard !current else {
                return false
            }
            current = true
            return true
        }
    }

    func clear() {
        acquired.withLock { $0 = false }
    }

    func takeIfAcquired() -> Bool {
        acquired.withLock { current in
            defer { current = false }
            return current
        }
    }
}
