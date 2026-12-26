import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
import UIKit

struct PendingControlCenterPowerRequest: Equatable, Sendable {
    let request: OSSurfacePowerRequest
    let lockGeneration: UInt64

    var hostID: UUID {
        request.hostID
    }
}

extension PairedHostRecord {
    func routesInUse(hasTailscaleSignIn: Bool) -> [TransportRoute] {
        let withoutTailscale = parsedRoutes.filter { route in
            if case .tailnet = route { false } else { true }
        }
        return hasTailscaleSignIn || withoutTailscale.isEmpty ? parsedRoutes : withoutTailscale
    }
}

struct ActivePowerActionTask {
    let hostID: UUID
    let task: Task<OSSurfacePowerExecutionResult, Never>
}

struct FailedQuickAction: Equatable {
    let hostID: UUID
    let text: LocalizedStringResource
}

extension WorkspaceStore {
    func handleOSSurfacePowerRequest(_ request: OSSurfacePowerRequest) async -> OSSurfacePowerExecutionResult {
        if request.source == .controlCenter {
            skipStart()
            if faceIDLockController.isLocked || !isSceneActive {
                pendingControlCenterPowerRequest = PendingControlCenterPowerRequest(
                    request: request,
                    lockGeneration: faceIDLockController.lockGeneration
                )
                return .deferred
            }
            pendingControlCenterPowerRequest = nil
        }
        return await executeOSSurfacePowerRequest(request)
    }

    func drainPendingControlCenterPowerRequestIfReady() {
        guard !faceIDLockController.isLocked,
              isSceneActive,
              let pending = pendingControlCenterPowerRequest,
              controlCenterPowerTask == nil
        else {
            return
        }
        pendingControlCenterPowerRequest = nil
        guard pending.lockGeneration == faceIDLockController.lockGeneration else {
            return
        }
        controlCenterPowerTask = Task { @MainActor [weak self] in
            defer {
                self?.controlCenterPowerTask = nil
                self?.drainPendingControlCenterPowerRequestIfReady()
            }
            guard let self else {
                return
            }
            _ = await self.executeOSSurfacePowerRequest(pending.request)
        }
    }

    func clearPendingControlCenterPowerRequest() {
        pendingControlCenterPowerRequest = nil
        controlCenterPowerTask?.cancel()
        controlCenterPowerTask = nil
    }

    func cancelActivePowerActionTasks() {
        controlCenterPowerTask?.cancel()
        controlCenterPowerTask = nil
        let running = activePowerActionTasks
        activePowerActionTasks.removeAll()
        for entry in running.values {
            entry.task.cancel()
        }
    }

    func cancelAllPendingPowerActionsForLock() {
        clearPendingControlCenterPowerRequest()
        cancelActivePowerActionTasks()
        cancelPendingWake()
        cancelActiveWakeIntentTasks()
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
        noteMac(publicKeyHex, is: powerState, at: now)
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
        let hostStore = hostStore
        await enqueueHostKeychainOperation { () async in
            await WidgetSnapshotWriteCoordinator.shared.updatePowerState(
                PowerSnapshotWriteRequest(
                    hostID: hostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds
                ),
                hostStore: hostStore,
                snapshotStore: store,
                reloadTimelines: reload
            )
        }
    }

    private func executeOSSurfacePowerRequest(
        _ request: OSSurfacePowerRequest
    ) async -> OSSurfacePowerExecutionResult {
        let hostName = pairedHostName(for: request.hostID)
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
        activePowerActionTasks[taskID] = ActivePowerActionTask(hostID: request.hostID, task: task)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        activePowerActionTasks.removeValue(forKey: taskID)
        let currentHostName = pairedHostName(for: request.hostID)
        let isStopped = [.failed(.appLocked), .failed(.cancelled)].contains(result)
        if hostName != nil, currentHostName == nil, isStopped {
            return .failed(.hostNotFound)
        }
        let notice = OSSurfacePowerDialogCopy.message(
            for: result,
            action: request.action,
            hostName: currentHostName ?? "Mac"
        )
        productivity.isPowerActionDone = if case .succeeded = result { true } else { false }
        productivity.lastPowerActionNotice = notice
        if case let .failed(error) = result, error != .needsPlan, !isSleepCardShown(ofHost: request.hostID) {
            lastErrorMessage = notice
            productivity.failedQuickAction = FailedQuickAction(hostID: request.hostID, text: notice)
        }
        if case let .succeeded(update) = result, update.powerState == .asleep {
            showConfirmedSleep(ofHost: request.hostID)
        }
        return result
    }

    private func isSleepCardShown(ofHost hostID: UUID) -> Bool {
        endedSession.map { $0.end == .macSlept && $0.isOf(hostID: hostID) } ?? false
    }

    private func showConfirmedSleep(ofHost hostID: UUID) {
        guard let host = pairedHosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            return
        }
        let hasOldCard = endedSession.map { $0.end != .macSlept && $0.isOf(hostID: hostID) } ?? false
        let failed = productivity.failedQuickAction
        let hasOldNotice = failed?.hostID == hostID && failed?.text == lastErrorMessage
        if hasOldCard || hasOldNotice {
            showSessionEnd(.macSlept, of: host)
        }
    }

    private func pairedHostName(for hostID: UUID) -> String? {
        pairedHosts.first { WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID }?.hostName
    }

    private func makeOSSurfacePowerCoordinator() -> OSSurfacePowerCoordinator {
        OSSurfacePowerCoordinator(
            authorizationState: { [weak self] in
                await MainActor.run { self?.currentPowerAuthorizationState() ?? .lockedUnavailable }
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
            hasPlan: { [weak self] in
                await self?.hasPlanToStart() ?? false
            },
            sendPowerAction: { [weak self] action, record, hostPublicKey, clientKey, canSendPowerFrame in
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
                await self?.noteMac(withWidgetID: hostID, is: powerState, at: nowUnixSeconds)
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

    var effectiveTailnetPresence: TailnetAppPresence {
        tailnetPresence == .background && tailnetBackgroundLeaseCount > 0 ? .foreground : tailnetPresence
    }

    private func currentPowerAuthorizationState() -> PowerAuthorizationState {
        PowerAuthorizationState(
            isAppLocked: faceIDLockController.isLocked,
            lockGeneration: faceIDLockController.lockGeneration,
            isProtectedDataAvailable: isProtectedDataAvailable?() ?? UIApplication.shared.isProtectedDataAvailable
        )
    }

    func loadLiveHostsForPowerIntent() async throws -> [PairedHostRecord] {
        let result: Result<[PairedHostRecord], any Error> = await enqueueHostKeychainOperation { () async in
            do {
                let hosts = try await self.hostStore.loadHosts()
                return .success(hosts)
            } catch {
                return .failure(error)
            }
        }
        let hosts = try result.get()
        pairedHosts = hosts
        restoreMacFacts()
        return hosts
    }

    private func dispatchShortPowerAction(
        action: PowerActionKind,
        record: PairedHostRecord,
        hostPublicKey: NoisePublicKey,
        clientKey: NoisePrivateKey,
        canSendPowerFrame: @escaping @Sendable () async -> Bool
    ) async -> ShortPowerActionOutcome {
        let factBefore = firstScreen.facts[record.publicKeyHex]
        if action == .sleep {
            holdReconnect(to: record)
        }
        let dials = makeTailnetDials()
        let leaseAcquired = PowerLeaseFlag()

        let client = makeShortPowerActionClient(
            identityKey: clientKey,
            dials: dials,
            leaseAcquired: leaseAcquired
        )
        let outcome = await client.sendPowerAction(
            action,
            routes: record.routesInUse(hasTailscaleSignIn: tailnetSettings.hasStoredSignIn),
            hostPublicKey: hostPublicKey,
            canSendPowerFrame: canSendPowerFrame
        )
        let shouldReleaseLease = leaseAcquired.takeIfAcquired()
        await Task { @MainActor [weak self] in
            await dials.end()
            if shouldReleaseLease {
                await self?.endBackgroundTailnetPowerLease()
            }
        }.value
        if action == .sleep {
            releaseReconnect(to: record, after: outcome, factBefore: factBefore)
        } else if outcome.isRefusalOfAnAwakeMac {
            noteRefusal(ofHost: record.publicKeyHex, factBefore: factBefore)
        }
        return outcome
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
        let tailnetDialEndpoint: TailnetDialEndpointResolver = { [weak self] route in
            if let self {
                let ready = await self.prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: leaseAcquired)
                guard ready else {
                    return nil
                }
            }
            return await dials.dialEndpoint(for: route)
        }
        return ShortPowerActionClient(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            cloudflareAuthProvider: authProvider,
            addressCheck: ConnectionCheckEngine(
                hostAddressResolver: hostAddressResolver,
                tailnetDialEndpoint: tailnetDialEndpoint,
                cloudflareAuthProvider: authProvider,
                probeQUIC: connectionCheckProber ?? makeDefaultQUICProber(identityKey: identityKey),
                probeDualWSS: dualWSSCheckProber ?? makeDefaultDualWSSProber(identityKey: identityKey)
            ),
            nearby: searchNearbyMacs.map { NearbyPowerAction(clientStaticKey: identityKey, updates: $0) },
            sendQUIC: quicSender,
            sendDualWSS: dualWSSSender
        )
    }

    private var powerTailnetReadinessTimeoutSeconds: TimeInterval {
        let configured = Double(surfaceRequestTimeout.components.seconds)
            + Double(surfaceRequestTimeout.components.attoseconds) / 1_000_000_000_000_000_000
        return max(0.05, min(3.0, configured))
    }

    func prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: PowerLeaseFlag) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(powerTailnetReadinessTimeoutSeconds)
        if tailnetPresence == .background {
            if leaseAcquired.claimFirstAttempt() {
                guard let policyTask = beginBackgroundTailnetPowerLease() else {
                    leaseAcquired.clear()
                    return false
                }
                guard await BoundedTaskWait.awaitTask(policyTask, until: deadline) else {
                    return false
                }
            } else {
                guard leaseAcquired.isAcquired,
                      await BoundedTaskWait.awaitTask(tailnetPolicyTail, until: deadline)
                else {
                    return false
                }
            }
            return await waitForTailnetRunningForPowerIntent(until: deadline)
        }
        guard clientTailnet != nil else {
            return true
        }
        guard isRemoteAccessOn, tailnetSettings.hasStoredSignIn, await BoundedTaskWait.awaitTask(
            tailnetPolicyTail,
            until: deadline
        ) else {
            return false
        }
        return await waitForTailnetRunningForPowerIntent(until: deadline)
    }

    private func beginBackgroundTailnetPowerLease() -> Task<Void, Never>? {
        guard clientTailnet != nil, isRemoteAccessOn, tailnetSettings.hasStoredSignIn else {
            return nil
        }
        tailnetBackgroundLeaseCount += 1
        return enqueueTailnetPolicy()
    }

    func endBackgroundTailnetPowerLease() async {
        guard tailnetBackgroundLeaseCount > 0 else {
            return
        }
        tailnetBackgroundLeaseCount -= 1
        let stopTask = enqueueTailnetPolicy()
        _ = await BoundedTaskWait.awaitTask(stopTask, until: ContinuousClock.now + .milliseconds(250))
    }

    private func waitForTailnetRunningForPowerIntent(until deadline: ContinuousClock.Instant) async -> Bool {
        guard let clientTailnet else {
            return false
        }
        return await clientTailnet.waitUntilRunning(until: deadline)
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
                replySeconds: request.replySeconds,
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
                replySeconds: request.replySeconds,
                canSendPowerFrame: request.canSendPowerFrame
            )
        }
    }
}

final class PowerLeaseFlag: Sendable {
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
