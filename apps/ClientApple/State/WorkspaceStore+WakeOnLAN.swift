import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore
import UIKit

struct PendingWakeAttempt: Equatable, Identifiable, Sendable {
    let id: UUID
    let hostPublicKeyHex: String
    let hostName: String
}

struct WakeOnLANRuntimeState {
    struct ActiveIntentTask {
        let hostID: UUID
        let task: Task<OSSurfaceWakeExecutionResult, Never>
    }

    var activeWakeToken: UUID?
    var activeWakeTask: Task<OSSurfaceWakeExecutionResult, Never>?
    var activeWakeIntentTasks: [UUID: ActiveIntentTask] = [:]
    var entitlementStatusProvider: (@Sendable () -> WakeOnLANEntitlementStatus)?
    var clientOverride: WakeOnLANClient?
    var hasLocalNetworkOverride: (@MainActor @Sendable () -> Bool)?
    var timeoutSeconds: TimeInterval = 20.0
}

extension WorkspaceStore {
    var negotiatedProtocolFeatures: ProtocolFeatureSet? {
        sessionStateMachine.negotiatedFeatures
    }

    var activeWakeToken: UUID? {
        get { wakeRuntime.activeWakeToken }
        set { wakeRuntime.activeWakeToken = newValue }
    }

    var activeWakeTask: Task<OSSurfaceWakeExecutionResult, Never>? {
        get { wakeRuntime.activeWakeTask }
        set { wakeRuntime.activeWakeTask = newValue }
    }

    var activeWakeIntentTasks: [UUID: WakeOnLANRuntimeState.ActiveIntentTask] {
        get { wakeRuntime.activeWakeIntentTasks }
        set { wakeRuntime.activeWakeIntentTasks = newValue }
    }

    var wakeEntitlementStatusProvider: (@Sendable () -> WakeOnLANEntitlementStatus)? {
        get { wakeRuntime.entitlementStatusProvider }
        set { wakeRuntime.entitlementStatusProvider = newValue }
    }

    var wakeOnLANClientOverride: WakeOnLANClient? {
        get { wakeRuntime.clientOverride }
        set { wakeRuntime.clientOverride = newValue }
    }

    var wakeHasLocalNetworkOverride: (@MainActor @Sendable () -> Bool)? {
        get { wakeRuntime.hasLocalNetworkOverride }
        set { wakeRuntime.hasLocalNetworkOverride = newValue }
    }

    var wakeTimeoutSeconds: TimeInterval {
        get { wakeRuntime.timeoutSeconds }
        set { wakeRuntime.timeoutSeconds = newValue }
    }

    func hasSession(with host: PairedHostRecord) -> Bool {
        connectionState.isConnected && activeConnectedHostPublicKeyHex == host.publicKeyHex
    }

    func cancelPendingWake() {
        activeWakeTask?.cancel()
        activeWakeTask = nil
        activeWakeToken = nil
        pendingWakeAttempt = nil
    }

    func cancelPendingWake(forHostPublicKeyHex publicKeyHex: String) {
        if pendingWakeAttempt?.hostPublicKeyHex == publicKeyHex {
            cancelPendingWake()
        }
        cancelActiveWakeIntentTasks(forHostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex))
    }

    private func cancelActiveWakeIntentTasks(forHostID hostID: UUID) {
        for (taskID, entry) in activeWakeIntentTasks where entry.hostID == hostID {
            activeWakeIntentTasks.removeValue(forKey: taskID)
            entry.task.cancel()
        }
    }

    var canWakeMacs: Bool {
        (wakeEntitlementStatusProvider?() ?? WakeOnLANEntitlementChecker.appStatus) == .granted
    }

    @discardableResult
    func wakeHost(
        _ host: PairedHostRecord,
        connectWhenReady: Bool = true
    ) async -> OSSurfaceWakeExecutionResult {
        cancelPendingWake()
        let token = UUID()
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        activeWakeToken = token
        pendingWakeAttempt = PendingWakeAttempt(
            id: token,
            hostPublicKeyHex: host.publicKeyHex,
            hostName: host.hostName
        )
        useUpStart()
        lastErrorMessage = nil

        let task = Task<OSSurfaceWakeExecutionResult, Never> { @MainActor [weak self] in
            guard let self else {
                return .failed(.cancelled)
            }
            return await self.makeOSSurfaceWakeCoordinator().runWakeIntent(hostID: hostID)
        }
        activeWakeTask = task

        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }

        let isStillCurrent = activeWakeToken == token
        if isStillCurrent {
            activeWakeTask = nil
            activeWakeToken = nil
            pendingWakeAttempt = nil
        }

        switch result {
        case let .ready(_, route):
            guard isStillCurrent else {
                return .failed(.cancelled)
            }
            guard let targetHost = pairedHosts.first(where: { $0.publicKeyHex == host.publicKeyHex }) else {
                return .failed(.hostNotFound)
            }
            if connectWhenReady,
               isSceneActive,
               !faceIDLockController.shouldBlockVideoFrames,
               !connectionState.isConnected,
               operationState == .idle {
                try? await connect(to: targetHost, preferredRoute: route, replacePendingConnect: true)
            }
            return result
        case let .failed(error):
            if isStillCurrent, error != .cancelled, error != .needsPlan {
                lastErrorMessage = OSSurfaceWakeDialogCopy.message(for: result, hostName: host.hostName)
            }
            return result
        }
    }

    func handleOSSurfaceWakeRequest(hostID: UUID) async -> OSSurfaceWakeExecutionResult {
        cancelActiveWakeIntentTasks(forHostID: hostID)
        let coordinator = makeOSSurfaceWakeCoordinator(timeoutSeconds: min(wakeTimeoutSeconds, 12.0))
        let taskID = UUID()
        let task = Task<OSSurfaceWakeExecutionResult, Never> {
            await coordinator.runWakeIntent(hostID: hostID)
        }
        activeWakeIntentTasks[taskID] = WakeOnLANRuntimeState.ActiveIntentTask(hostID: hostID, task: task)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        activeWakeIntentTasks.removeValue(forKey: taskID)
        guard result == .failed(.cancelled), !Task.isCancelled else {
            return result
        }
        return await resultOfNewerWake(forHostID: hostID) ?? result
    }

    private func resultOfNewerWake(forHostID hostID: UUID) async -> OSSurfaceWakeExecutionResult? {
        var joinedTaskIDs: Set<UUID> = []
        var result: OSSurfaceWakeExecutionResult?
        while result == nil || result == .failed(.cancelled),
              let (taskID, newer) = activeWakeIntentTasks.first(where: { taskID, entry in
                  entry.hostID == hostID && !joinedTaskIDs.contains(taskID)
              }) {
            joinedTaskIDs.insert(taskID)
            result = await newer.task.value
        }
        return result
    }

    func cancelActiveWakeIntentTasks() {
        let running = activeWakeIntentTasks
        activeWakeIntentTasks.removeAll()
        for entry in running.values {
            entry.task.cancel()
        }
    }

    func handleIncomingHostWakeInfo(_ info: HostWakeInfo, token: UUID) async {
        guard activeSessionToken == token,
              let hostPublicKeyHex = activeConnectedHostPublicKeyHex
        else {
            return
        }
        let macAddresses = info.macAddresses
        let updated: PairedHostRecord? = await enqueueHostKeychainOperation { () async in
            try? await self.hostStore.updateWakeMACAddresses(
                publicKeyHex: hostPublicKeyHex,
                macAddresses: macAddresses
            )
        }
        guard let updated else {
            return
        }
        if let index = pairedHosts.firstIndex(where: { $0.publicKeyHex == hostPublicKeyHex }) {
            pairedHosts[index] = updated
        }
    }

    func currentHasLocalNetworkForWake() -> Bool {
        if let override = wakeHasLocalNetworkOverride {
            return override()
        }
        if let snapshot = lastNetworkPathSnapshot {
            return snapshot.isSatisfied && snapshot.hasLocalNetworkInterface
        }
        return WakeOnLANBroadcastTargets.hasActiveLocalIPv4Interface()
    }

    private func makeOSSurfaceWakeCoordinator(timeoutSeconds: TimeInterval? = nil) -> OSSurfaceWakeCoordinator {
        let resolvedTimeout = timeoutSeconds ?? wakeTimeoutSeconds
        let entitlementProvider = wakeEntitlementStatusProvider ?? { WakeOnLANEntitlementChecker.status() }
        let clientOverride = wakeOnLANClientOverride
        let addressResolver = hostAddressResolver
        return OSSurfaceWakeCoordinator(
            authorizationState: { [weak self] in
                await MainActor.run { self?.currentWakeAuthorizationState() ?? .lockedUnavailable }
            },
            isPairing: { [weak self] in
                await MainActor.run { self?.operationState == .pairing }
            },
            loadHosts: { [weak self] in
                guard let self else {
                    throw ClientKeychainError.readFailed("WorkspaceStore unavailable")
                }
                return try await self.loadLiveHostsForWake()
            },
            hasPlan: { [weak self] in
                await self?.hasPlanToStart() ?? false
            },
            loadIdentityKey: { [weak self] in
                guard let self else {
                    throw ClientKeychainError.readFailed("WorkspaceStore unavailable")
                }
                return try await MainActor.run { try self.identityStore.loadExistingStaticKey() }
            },
            entitlementStatus: entitlementProvider,
            hasLocalNetwork: { [weak self] in
                await MainActor.run { self?.currentHasLocalNetworkForWake() ?? false }
            },
            wakeHost: { request, identityKey in
                let client = clientOverride ?? WakeOnLANClient(
                    clientStaticKey: identityKey,
                    hostAddressResolver: addressResolver
                )
                return await client.wakeHost(request)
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
            timeoutSeconds: resolvedTimeout,
            onHostMissing: { [weak self] in
                await self?.syncWidgetSnapshotsSerialized()
            }
        )
    }

    private func currentWakeAuthorizationState() -> PowerAuthorizationState {
        PowerAuthorizationState(
            isAppLocked: faceIDLockController.isLocked,
            lockGeneration: faceIDLockController.lockGeneration,
            isProtectedDataAvailable: isProtectedDataAvailable?() ?? UIApplication.shared.isProtectedDataAvailable
        )
    }

    private func loadLiveHostsForWake() async throws -> [PairedHostRecord] {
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
}
