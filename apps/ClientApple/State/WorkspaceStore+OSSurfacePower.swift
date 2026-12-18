import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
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

    func recordWidgetHostPowerState(
        forHostPublicKeyHex publicKeyHex: String,
        powerState: WidgetHostPowerState
    ) {
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
        let store = widgetSnapshotStore
        let reload = onReloadWidgetTimelines
        let now = clock()
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await self.enqueueHostKeychainOperation { () async in
                do {
                    try store.updatePowerStateSnapshot(
                        hostID: hostID,
                        powerState: powerState,
                        nowUnixSeconds: now
                    )
                    reload()
                } catch {
                    return
                }
            }
        }
    }

    private func executeOSSurfacePowerRequest(
        _ request: OSSurfacePowerRequest
    ) async -> OSSurfacePowerExecutionResult {
        let coordinator = makeOSSurfacePowerCoordinator()
        let result = await coordinator.runPowerIntent(
            hostID: request.hostID,
            action: request.action.powerActionKind,
            source: request.source
        )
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
            isAppLocked: { [weak self] in
                await MainActor.run { self?.faceIDLockController.isLocked ?? true }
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
                await MainActor.run {
                    guard let self else { return false }
                    self.pairedHosts = allHosts
                    return self.effectiveEntitlement().accessLevel(for: host, in: allHosts) == .fullControl
                }
            },
            sendPowerAction: { [weak self] action, record, _, hostPublicKey, clientKey in
                guard let self else {
                    return .unreachable(.connectionClosedBeforeHandshake)
                }
                return await self.dispatchShortPowerAction(
                    action: action,
                    record: record,
                    hostPublicKey: hostPublicKey,
                    clientKey: clientKey
                )
            },
            snapshotStore: widgetSnapshotStore,
            clock: clock,
            onReloadWidgetTimelines: onReloadWidgetTimelines,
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
        clientKey: NoisePrivateKey
    ) async -> ShortPowerActionOutcome {
        let suppressedToken = prepareSleepFailoverSuppressionIfNeeded(
            action: action,
            hostPublicKeyHex: record.publicKeyHex
        )
        let dials = makeTailnetDials()
        defer { Task { await dials.end() } }

        let client = makeShortPowerActionClient(identityKey: clientKey, dials: dials)
        let allowance = liveHostAllowance(forHostPublicKeyHex: record.publicKeyHex)
        let outcome = await client.sendPowerAction(
            action,
            routes: record.parsedRoutes,
            hostPublicKey: hostPublicKey,
            hostAllowance: allowance
        )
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
        dials: TailnetDialScope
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
            tailnetDialEndpoint: { await dials.dialEndpoint(for: $0) },
            cloudflareAuthProvider: authProvider,
            sendQUIC: quicSender,
            sendDualWSS: dualWSSSender
        )
    }

    private func makeDefaultShortPowerQUICSender(
        identityKey: NoisePrivateKey
    ) -> ShortPowerActionClient.QUICPowerActionSender {
        { action, requestID, host, port, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: identityKey)
            return try await transport.sendPowerAction(
                action,
                requestID: requestID,
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    private func makeDefaultShortPowerDualWSSSender(
        identityKey: NoisePrivateKey
    ) -> ShortPowerActionClient.DualWSSPowerActionSender {
        let resolver = dualWSSEndpointResolver
        return { action, requestID, route, auth, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let endpoint = try resolver(route, auth)
            let client = ClientDualWebSocketTransport(clientStaticKey: identityKey)
            return try await client.sendPowerAction(
                action,
                requestID: requestID,
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }
}
