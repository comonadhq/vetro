import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
import UIKit

enum OSSurfaceWakeError: Error, Equatable, Sendable {
    case appLocked
    case keychainLocked
    case busyPairing
    case hostNotFound
    case needsPlan
    case missingEntitlement
    case localNetworkPermissionDenied
    case missingMACAddress
    case notOnLocalNetwork
    case authFailed
    case protocolVersionMismatch(UInt16)
    case timedOut
    case broadcastFailed
    case cancelled
}

enum OSSurfaceWakeExecutionResult: Equatable, Sendable {
    case ready(HostPowerUpdate, route: TransportRoute)
    case failed(OSSurfaceWakeError)
}

enum OSSurfaceWakeDispatch {
    typealias Handler = @MainActor @Sendable (UUID) async -> OSSurfaceWakeExecutionResult

    private static let handlerState = Mutex<Handler?>(nil)

    static func registerHandler(_ handler: Handler?) {
        handlerState.withLock { $0 = handler }
    }

    static func hasRegisteredHandler() -> Bool {
        handlerState.withLock { $0 != nil }
    }

    @MainActor
    static func submit(hostID: UUID) async -> OSSurfaceWakeExecutionResult {
        let handler = handlerState.withLock { $0 }
        guard let handler else {
            return .failed(.cancelled)
        }
        return await handler(hostID)
    }
}

struct OSSurfaceWakeCoordinator: Sendable {
    typealias WakeExecutor = @Sendable (
        WakeOnLANRequest,
        NoisePrivateKey
    ) async -> Result<WakeOnLANReady, WakeOnLANError>

    let authorizationState: @Sendable () async -> PowerAuthorizationState
    let isPairing: @Sendable () async -> Bool
    let loadHosts: @Sendable () async throws -> [PairedHostRecord]
    let hasPlan: @Sendable () async -> Bool
    let loadIdentityKey: @Sendable () async throws -> NoisePrivateKey?
    let entitlementStatus: @Sendable () -> WakeOnLANEntitlementStatus
    let hasLocalNetwork: @Sendable () async -> Bool
    let wakeHost: WakeExecutor
    let updatePowerStateSnapshot: @Sendable (UUID, WidgetHostPowerState, Int64) async -> Void
    let clock: @Sendable () -> Int64
    let timeoutSeconds: TimeInterval
    let onHostMissing: @Sendable () async -> Void
    var deviceLock = DeviceLockWatch()

    func runWakeIntent(hostID: UUID) async -> OSSurfaceWakeExecutionResult {
        let run = await deviceLock.run {
            await runWhileUnlocked(hostID: hostID)
        }
        switch run.value {
        case .failed(.appLocked) where run.deviceLocked, .failed(.cancelled) where run.deviceLocked:
            return .failed(.keychainLocked)
        default:
            return run.value
        }
    }

    private func runWhileUnlocked(hostID: UUID) async -> OSSurfaceWakeExecutionResult {
        let initialAuth = await authorizationState()
        if let blocked = blockedError(from: initialAuth, expectedGeneration: initialAuth.lockGeneration) {
            return .failed(blocked)
        }
        let expectedGeneration = initialAuth.lockGeneration
        if await isPairing() {
            return .failed(.busyPairing)
        }
        let entitlement = entitlementStatus()
        guard entitlement == .granted else {
            return .failed(.missingEntitlement)
        }
        let resolved: ResolvedWakeCredentials
        switch await resolveCredentials(hostID: hostID, expectedGeneration: expectedGeneration) {
        case let .failure(error):
            return .failed(error)
        case let .success(credentials):
            resolved = credentials
        }

        let macAddresses = resolved.record.parsedWakeMACAddresses
        guard !macAddresses.isEmpty else {
            return .failed(.missingMACAddress)
        }
        let lanRoutes = resolved.record.parsedRoutes.filter(\.isLocalNetwork)
        guard await hasLocalNetwork(), !lanRoutes.isEmpty else {
            return .failed(.notOnLocalNetwork)
        }

        let request = makeWakeRequest(
            macAddresses: macAddresses,
            lanRoutes: lanRoutes,
            hostPublicKey: resolved.hostPublicKey,
            entitlement: entitlement,
            expectedGeneration: expectedGeneration
        )
        let outcome = await wakeHost(request, resolved.identityKey)
        switch outcome {
        case let .success(ready):
            if let blocked = await checkAuthorizationError(expectedGeneration: expectedGeneration) {
                return .failed(blocked)
            }
            if let pairingError = await verifyHostStillPaired(hostID: hostID) {
                return .failed(pairingError)
            }
            await updatePowerStateSnapshot(hostID, .awake, clock())
            return .ready(
                HostPowerUpdate(hostID: hostID, hostName: resolved.record.hostName, powerState: .awake),
                route: ready.route
            )
        case let .failure(error):
            return await mapWakeFailure(error, expectedGeneration: expectedGeneration)
        }
    }

    private func makeWakeRequest(
        macAddresses: [MACAddress],
        lanRoutes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        entitlement: WakeOnLANEntitlementStatus,
        expectedGeneration: UInt64
    ) -> WakeOnLANRequest {
        WakeOnLANRequest(
            macAddresses: macAddresses,
            lanRoutes: lanRoutes,
            hostPublicKey: hostPublicKey,
            hasLocalNetwork: hasLocalNetwork,
            entitlementStatus: entitlement,
            timeoutSeconds: timeoutSeconds,
            canProceed: {
                guard !Task.isCancelled, await !isPairing() else {
                    return false
                }
                let current = await authorizationState()
                return current.isProtectedDataAvailable
                    && !current.isAppLocked
                    && current.lockGeneration == expectedGeneration
            }
        )
    }

    private struct ResolvedWakeCredentials {
        let record: PairedHostRecord
        let hostPublicKey: NoisePublicKey
        let identityKey: NoisePrivateKey
    }

    private func resolveCredentials(
        hostID: UUID,
        expectedGeneration: UInt64
    ) async -> Result<ResolvedWakeCredentials, OSSurfaceWakeError> {
        let liveHosts: [PairedHostRecord]
        do {
            liveHosts = try await loadHosts()
        } catch {
            return .failure(.keychainLocked)
        }
        if let blocked = await checkAuthorizationError(expectedGeneration: expectedGeneration) {
            return .failure(blocked)
        }
        guard let record = liveHosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            await onHostMissing()
            return .failure(.hostNotFound)
        }
        guard await hasPlan() else {
            return .failure(.needsPlan)
        }
        let identityKey: NoisePrivateKey
        do {
            guard let existingKey = try await loadIdentityKey() else {
                return .failure(.authFailed)
            }
            identityKey = existingKey
        } catch {
            return .failure(.keychainLocked)
        }
        guard let hostPublicKey = try? record.noisePublicKey() else {
            return .failure(.authFailed)
        }
        if let blocked = await checkAuthorizationError(expectedGeneration: expectedGeneration) {
            return .failure(blocked)
        }
        return .success(
            ResolvedWakeCredentials(
                record: record,
                hostPublicKey: hostPublicKey,
                identityKey: identityKey
            )
        )
    }

    private func verifyHostStillPaired(hostID: UUID) async -> OSSurfaceWakeError? {
        let liveHosts: [PairedHostRecord]
        do {
            liveHosts = try await loadHosts()
        } catch {
            return .keychainLocked
        }
        guard liveHosts.contains(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            await onHostMissing()
            return .hostNotFound
        }
        return nil
    }

    private func blockedError(
        from state: PowerAuthorizationState,
        expectedGeneration: UInt64
    ) -> OSSurfaceWakeError? {
        if !state.isProtectedDataAvailable {
            return .keychainLocked
        }
        if state.isAppLocked || state.lockGeneration != expectedGeneration {
            return .appLocked
        }
        return nil
    }

    private func checkAuthorizationError(expectedGeneration: UInt64) async -> OSSurfaceWakeError? {
        let current = await authorizationState()
        if let blocked = blockedError(from: current, expectedGeneration: expectedGeneration) {
            return blocked
        }
        if await isPairing() {
            return .busyPairing
        }
        if Task.isCancelled {
            return .cancelled
        }
        return nil
    }

    private func mapWakeFailure(
        _ error: WakeOnLANError,
        expectedGeneration: UInt64
    ) async -> OSSurfaceWakeExecutionResult {
        switch error {
        case .cancelled:
            let blocked = await checkAuthorizationError(expectedGeneration: expectedGeneration) ?? .cancelled
            return .failed(blocked)
        case .missingEntitlement:
            return .failed(.missingEntitlement)
        case .localNetworkPermissionDenied:
            return .failed(.localNetworkPermissionDenied)
        case .missingMACAddress:
            return .failed(.missingMACAddress)
        case .notOnLocalNetwork:
            return .failed(.notOnLocalNetwork)
        case .authFailed:
            return .failed(.authFailed)
        case let .protocolVersionMismatch(version):
            return .failed(.protocolVersionMismatch(version))
        case .timedOut:
            return .failed(.timedOut)
        case .broadcastFailed:
            return .failed(.broadcastFailed)
        }
    }
}

struct FallbackWakeDependencies {
    let authorizationState: @Sendable () async -> PowerAuthorizationState
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let entitlementAdapter: StoreKitEntitlementAdapter
    let snapshotStore: WidgetSnapshotStore
    let reloadTimelines: @Sendable () -> Void
    let entitlementStatus: @Sendable () -> WakeOnLANEntitlementStatus
    let hasLocalNetwork: @Sendable () async -> Bool
    let wakeExecutor: OSSurfaceWakeCoordinator.WakeExecutor?
    let timeoutSeconds: TimeInterval
    var deviceLock = DeviceLockWatch()

    @MainActor
    static func live() -> Self {
        let lockPreferenceKey = FaceIDLockController.preferenceKey
        return Self(
            authorizationState: {
                let locked = UserDefaultsClientPreferenceBackend().bool(forKey: lockPreferenceKey)
                let protectedAvailable = await MainActor.run { UIApplication.shared.isProtectedDataAvailable }
                return PowerAuthorizationState(
                    isAppLocked: locked,
                    lockGeneration: 0,
                    isProtectedDataAvailable: protectedAvailable
                )
            },
            hostStore: PairedHostStore(),
            identityStore: ClientIdentityStore(),
            entitlementAdapter: StoreKitEntitlementAdapter(),
            snapshotStore: WidgetSnapshotStoreRegistry.activeStore(),
            reloadTimelines: { WorkspaceStore.defaultReloadWidgetTimelines() },
            entitlementStatus: { WakeOnLANEntitlementChecker.status() },
            hasLocalNetwork: { WakeOnLANBroadcastTargets.hasActiveLocalIPv4Interface() },
            wakeExecutor: nil,
            timeoutSeconds: 12.0
        )
    }
}

@MainActor
extension OSSurfaceWakeCoordinator {
    static func makeLiveFallback(dependencies: FallbackWakeDependencies = .live()) -> Self {
        let hostStore = dependencies.hostStore
        let identityStore = dependencies.identityStore
        let entitlementAdapter = dependencies.entitlementAdapter
        let snapshotStore = dependencies.snapshotStore
        let reloadTimelines = dependencies.reloadTimelines
        return Self(
            authorizationState: dependencies.authorizationState,
            isPairing: { false },
            loadHosts: { try await hostStore.loadHosts() },
            hasPlan: { await entitlementAdapter.hasPlan() },
            loadIdentityKey: { try identityStore.loadExistingStaticKey() },
            entitlementStatus: dependencies.entitlementStatus,
            hasLocalNetwork: dependencies.hasLocalNetwork,
            wakeHost: dependencies.wakeExecutor ?? { request, identityKey in
                await WakeOnLANClient(clientStaticKey: identityKey).wakeHost(request)
            },
            updatePowerStateSnapshot: { hostID, powerState, nowUnixSeconds in
                await WidgetSnapshotWriteCoordinator.shared.updatePowerState(
                    PowerSnapshotWriteRequest(
                        hostID: hostID,
                        powerState: powerState,
                        nowUnixSeconds: nowUnixSeconds
                    ),
                    hostStore: hostStore,
                    snapshotStore: snapshotStore,
                    reloadTimelines: reloadTimelines
                )
            },
            clock: { Int64(Date().timeIntervalSince1970) },
            timeoutSeconds: dependencies.timeoutSeconds,
            onHostMissing: {},
            deviceLock: dependencies.deviceLock
        )
    }
}

enum OSSurfaceWakeDialogCopy {
    static func message(
        for result: OSSurfaceWakeExecutionResult,
        hostName: String
    ) -> LocalizedStringResource {
        switch result {
        case let .ready(update, _):
            "\(update.hostName) is awake and ready."
        case let .failed(error):
            errorMessage(for: error, hostName: hostName)
        }
    }

    private static func errorMessage(
        for error: OSSurfaceWakeError,
        hostName: String
    ) -> LocalizedStringResource {
        switch error {
        case .appLocked, .keychainLocked, .busyPairing, .hostNotFound, .needsPlan,
             .missingEntitlement, .localNetworkPermissionDenied, .missingMACAddress:
            localErrorMessage(for: error, hostName: hostName)
        case .notOnLocalNetwork, .authFailed, .protocolVersionMismatch,
             .timedOut, .broadcastFailed, .cancelled:
            networkErrorMessage(for: error, hostName: hostName)
        }
    }

    private static func localErrorMessage(
        for error: OSSurfaceWakeError,
        hostName: String
    ) -> LocalizedStringResource {
        switch error {
        case .appLocked:
            "App Lock is on, so this works only in Vetro. Open Vetro and do it there."
        case .keychainLocked:
            "This device is locked. Unlock it, then try again."
        case .busyPairing:
            "A pairing is open. Finish it, then try again."
        case .hostNotFound:
            "\(hostName) is not paired now. Pair it again."
        case .needsPlan:
            PersonalUpgradeCopy.actionNeedsPlan
        case .missingEntitlement:
            "This version of Vetro cannot wake a Mac yet. Wake the Mac with its keyboard."
        case .localNetworkPermissionDenied:
            """
            Vetro cannot see your network, so it cannot wake \(hostName). Allow Local Network for Vetro in the \
            Settings app.
            """
        case .missingMACAddress:
            "This device does not know how to wake \(hostName) yet. Connect to it one time on the same network."
        case .notOnLocalNetwork, .authFailed, .protocolVersionMismatch,
             .timedOut, .broadcastFailed, .cancelled:
            "Wake cancelled for \(hostName)."
        }
    }

    private static func networkErrorMessage(
        for error: OSSurfaceWakeError,
        hostName: String
    ) -> LocalizedStringResource {
        switch error {
        case .notOnLocalNetwork:
            "\(hostName) is on another network. Join its network to wake it."
        case .authFailed:
            "\(hostName) does not know this device. Pair it again."
        case .protocolVersionMismatch:
            "The two Vetro apps do not match. Update Vetro on this device and on the Mac."
        case .timedOut:
            "\(hostName) did not wake up. Wake it with its keyboard."
        case .broadcastFailed:
            "This device could not wake \(hostName). Check the Wi-Fi, then try again."
        case .cancelled, .appLocked, .keychainLocked, .busyPairing, .hostNotFound, .needsPlan,
             .missingEntitlement, .localNetworkPermissionDenied, .missingMACAddress:
            "Wake cancelled for \(hostName)."
        }
    }
}
