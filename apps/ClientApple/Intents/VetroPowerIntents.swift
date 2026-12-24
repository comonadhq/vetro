import AppIntents
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension HostPowerControlAction {
    var powerActionKind: PowerActionKind {
        switch self {
        case .lock:
            .lock
        case .sleep:
            .sleep
        }
    }
}

struct PowerAuthorizationState: Equatable, Sendable {
    static let lockedUnavailable = Self(isAppLocked: true, lockGeneration: 0, isProtectedDataAvailable: false)

    let isAppLocked: Bool
    let lockGeneration: UInt64
    let isProtectedDataAvailable: Bool
}

struct OSSurfacePowerCoordinator: Sendable {
    typealias ShortPowerActionSender = @Sendable (
        PowerActionKind,
        PairedHostRecord,
        NoisePublicKey,
        NoisePrivateKey,
        @escaping @Sendable () async -> Bool
    ) async -> ShortPowerActionOutcome

    let authorizationState: @Sendable () async -> PowerAuthorizationState
    let isPairing: @Sendable () async -> Bool
    let loadHosts: @Sendable () async throws -> [PairedHostRecord]
    let loadIdentityKey: @Sendable () async throws -> NoisePrivateKey?
    let hasPlan: @Sendable () async -> Bool
    let sendPowerAction: ShortPowerActionSender
    let updatePowerStateSnapshot: @Sendable (UUID, WidgetHostPowerState, Int64) async -> Void
    let clock: @Sendable () -> Int64
    let onHostMissing: @Sendable () async -> Void
    var deviceLock = DeviceLockWatch()

    func runPowerIntent(
        hostID: UUID,
        action: PowerActionKind,
        source _: OSSurfacePowerSource = .appIntent
    ) async -> OSSurfacePowerExecutionResult {
        let run = await deviceLock.run {
            await runWhileUnlocked(hostID: hostID, action: action)
        }
        switch run.value {
        case .failed(.appLocked) where run.deviceLocked:
            return .failed(.keychainLocked)
        default:
            return run.value
        }
    }

    private func runWhileUnlocked(hostID: UUID, action: PowerActionKind) async -> OSSurfacePowerExecutionResult {
        let initialAuth = await authorizationState()
        if let blocked = blockedError(from: initialAuth, expectedGeneration: initialAuth.lockGeneration) {
            return .failed(blocked)
        }
        let expectedGeneration = initialAuth.lockGeneration
        if await isPairing() {
            return .failed(.busyPairing)
        }
        switch await resolveCredentials(hostID: hostID, expectedGeneration: expectedGeneration) {
        case let .failure(error):
            return .failed(error)
        case let .success(resolved):
            let canSendPowerFrame: @Sendable () async -> Bool = {
                guard !Task.isCancelled else {
                    return false
                }
                let current = await authorizationState()
                return current.isProtectedDataAvailable
                    && !current.isAppLocked
                    && current.lockGeneration == expectedGeneration
            }
            let outcome = await sendPowerAction(
                action,
                resolved.record,
                resolved.hostPublicKey,
                resolved.identityKey,
                canSendPowerFrame
            )
            switch outcome {
            case .cancelled, .unreachable:
                if let blocked = await checkAuthorizationError(expectedGeneration: expectedGeneration) {
                    return .failed(blocked)
                }
            default:
                break
            }
            return await finalizeOutcome(
                outcome,
                hostID: hostID,
                hostName: resolved.record.hostName,
                action: action
            )
        }
    }

    private struct ResolvedPowerCredentials {
        let record: PairedHostRecord
        let hostPublicKey: NoisePublicKey
        let identityKey: NoisePrivateKey
    }

    private func resolveCredentials(
        hostID: UUID,
        expectedGeneration: UInt64
    ) async -> Result<ResolvedPowerCredentials, OSSurfacePowerError> {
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
            ResolvedPowerCredentials(
                record: record,
                hostPublicKey: hostPublicKey,
                identityKey: identityKey
            )
        )
    }

    private func blockedError(
        from state: PowerAuthorizationState,
        expectedGeneration: UInt64
    ) -> OSSurfacePowerError? {
        if !state.isProtectedDataAvailable {
            return .keychainLocked
        }
        if state.isAppLocked || state.lockGeneration != expectedGeneration {
            return .appLocked
        }
        return nil
    }

    private func checkAuthorizationError(expectedGeneration: UInt64) async -> OSSurfacePowerError? {
        let current = await authorizationState()
        if let blocked = blockedError(from: current, expectedGeneration: expectedGeneration) {
            return blocked
        }
        if Task.isCancelled {
            return .appLocked
        }
        return nil
    }

    private func finalizeOutcome(
        _ outcome: ShortPowerActionOutcome,
        hostID: UUID,
        hostName: String,
        action: PowerActionKind
    ) async -> OSSurfacePowerExecutionResult {
        switch outcome {
        case let .completed(result, _):
            await finalizeHostResult(result, hostID: hostID, hostName: hostName, action: action)
        case .cancelled:
            .failed(.appLocked)
        case .replyUncertain:
            .failed(.replyUncertain)
        case .authFailed:
            .failed(.authFailed)
        case .hostUnsupported:
            .failed(.hostUnsupported)
        case let .protocolVersionMismatch(version):
            .failed(.protocolVersionMismatch(version))
        case .peerDeniedByHost:
            .failed(.peerDeniedByHost)
        case .unreachable:
            .failed(.unreachable)
        }
    }

    private func finalizeHostResult(
        _ result: PowerActionResult,
        hostID: UUID,
        hostName: String,
        action: PowerActionKind
    ) async -> OSSurfacePowerExecutionResult {
        switch result.status {
        case .done:
            let nextState: WidgetHostPowerState = action == .lock ? .locked : .asleep
            await updatePowerStateSnapshot(hostID, nextState, clock())
            return .succeeded(HostPowerUpdate(hostID: hostID, hostName: hostName, powerState: nextState))
        case .refusedViewOnly:
            return .failed(.hostViewOnly)
        case .refusedNotReady:
            return .failed(.hostNotReady)
        case .failed:
            return .failed(.hostFailed)
        }
    }
}

enum OSSurfacePowerDialogCopy {
    static func message(
        for result: OSSurfacePowerExecutionResult,
        action: HostPowerControlAction,
        hostName: String
    ) -> LocalizedStringResource {
        switch result {
        case let .succeeded(update):
            switch update.powerState {
            case .locked:
                "Locked \(update.hostName)."
            case .asleep:
                "\(update.hostName) is going to sleep."
            case .awake, .unknown:
                "Completed power action for \(update.hostName)."
            }
        case .deferred:
            "Open Vetro to finish the power action for \(hostName)."
        case let .failed(error):
            errorMessage(for: error, action: action, hostName: hostName)
        }
    }

    private static func errorMessage(
        for error: OSSurfacePowerError,
        action: HostPowerControlAction,
        hostName: String
    ) -> LocalizedStringResource {
        if let local = localErrorMessage(for: error, hostName: hostName) {
            return local
        }
        return remoteErrorMessage(for: error, action: action, hostName: hostName)
    }

    private static func localErrorMessage(
        for error: OSSurfacePowerError,
        hostName: String
    ) -> LocalizedStringResource? {
        switch error {
        case .appLocked:
            "Unlock Vetro before running power actions."
        case .keychainLocked:
            "Unlock this device to access paired Hosts."
        case .busyPairing:
            "Finish pairing before running a Host power action."
        case .hostNotFound:
            "\(hostName) is no longer paired."
        case .needsPlan:
            PersonalUpgradeCopy.actionNeedsPlan
        case .hostViewOnly:
            "Power actions require full control."
        default:
            nil
        }
    }

    private static func remoteErrorMessage(
        for error: OSSurfacePowerError,
        action: HostPowerControlAction,
        hostName: String
    ) -> LocalizedStringResource {
        switch error {
        case .hostNotReady:
            "\(hostName) is not ready for that power action."
        case .hostFailed:
            action == .lock
                ? "Could not lock \(hostName)."
                : "Could not put \(hostName) to sleep."
        case .hostUnsupported:
            "Update Vetro on \(hostName) to use quick power actions."
        case .protocolVersionMismatch:
            "Update Vetro on both devices to run power actions."
        case .authFailed, .peerDeniedByHost:
            "Pair \(hostName) again to run power actions."
        case .replyUncertain:
            action == .lock
                ? "Sent lock request to \(hostName), but did not receive confirmation."
                : "Sent sleep request to \(hostName), but did not receive confirmation."
        default:
            "Could not reach \(hostName)."
        }
    }
}

struct LockHostIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock Host"
    static let description = IntentDescription("Lock a paired Host without opening a Session.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Host")
    var host: WidgetHostEntity

    init() {}

    init(host: WidgetHostEntity) {
        self.host = host
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await executeBackgroundPowerIntent(hostID: host.id, action: .lock)
        return .result(dialog: IntentDialog(OSSurfacePowerDialogCopy.message(
            for: result,
            action: .lock,
            hostName: host.displayName
        )))
    }
}

struct SleepHostIntent: AppIntent {
    static let title: LocalizedStringResource = "Sleep Host"
    static let description = IntentDescription("Put a paired Host to sleep without opening a Session.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Host")
    var host: WidgetHostEntity

    init() {}

    init(host: WidgetHostEntity) {
        self.host = host
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await executeBackgroundPowerIntent(hostID: host.id, action: .sleep)
        return .result(dialog: IntentDialog(OSSurfacePowerDialogCopy.message(
            for: result,
            action: .sleep,
            hostName: host.displayName
        )))
    }
}

struct WakeHostIntent: AppIntent {
    static let title: LocalizedStringResource = "Wake Host"
    static let description = IntentDescription("Wake a paired Host on your local network.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Host")
    var host: WidgetHostEntity

    init() {}

    init(host: WidgetHostEntity) {
        self.host = host
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await executeBackgroundWakeIntent(hostID: host.id)
        return .result(dialog: IntentDialog(OSSurfaceWakeDialogCopy.message(
            for: result,
            hostName: host.displayName
        )))
    }
}

@MainActor
private func executeBackgroundPowerIntent(
    hostID: UUID,
    action: HostPowerControlAction
) async -> OSSurfacePowerExecutionResult {
    if OSSurfacePowerDispatch.hasRegisteredHandler() {
        return await OSSurfacePowerDispatch.submit(
            OSSurfacePowerRequest(hostID: hostID, action: action, source: .appIntent)
        )
    }
    return await OSSurfacePowerCoordinator.makeLiveFallback().runPowerIntent(
        hostID: hostID,
        action: action.powerActionKind,
        source: .appIntent
    )
}

@MainActor
private func executeBackgroundWakeIntent(hostID: UUID) async -> OSSurfaceWakeExecutionResult {
    if OSSurfaceWakeDispatch.hasRegisteredHandler() {
        return await OSSurfaceWakeDispatch.submit(hostID: hostID)
    }
    return await OSSurfaceWakeCoordinator.makeLiveFallback().runWakeIntent(hostID: hostID)
}
