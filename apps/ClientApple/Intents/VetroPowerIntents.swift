import AppIntents
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore
import UIKit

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
    let isAppLocked: Bool
    let lockGeneration: UInt64
    let isProtectedDataAvailable: Bool
}

struct OSSurfacePowerCoordinator: Sendable {
    typealias ShortPowerActionSender = @Sendable (
        PowerActionKind,
        PairedHostRecord,
        [PairedHostRecord],
        NoisePublicKey,
        NoisePrivateKey,
        @escaping @Sendable () async -> Bool
    ) async -> ShortPowerActionOutcome

    let authorizationState: @Sendable () async -> PowerAuthorizationState
    let isPairing: @Sendable () async -> Bool
    let loadHosts: @Sendable () async throws -> [PairedHostRecord]
    let loadIdentityKey: @Sendable () async throws -> NoisePrivateKey?
    let isHostFullControl: @Sendable (PairedHostRecord, [PairedHostRecord]) async -> Bool
    let sendPowerAction: ShortPowerActionSender
    let updatePowerStateSnapshot: @Sendable (UUID, WidgetHostPowerState, Int64) async -> Void
    let clock: @Sendable () -> Int64
    let onHostMissing: @Sendable () async -> Void

    func runPowerIntent(
        hostID: UUID,
        action: PowerActionKind,
        source _: OSSurfacePowerSource = .appIntent
    ) async -> OSSurfacePowerExecutionResult {
        let initialAuth = await authorizationState()
        if let blocked = blockedError(from: initialAuth, expectedGeneration: initialAuth.lockGeneration) {
            return .failed(blocked)
        }
        let expectedLockGeneration = initialAuth.lockGeneration
        let canSendPowerFrame: @Sendable () async -> Bool = {
            guard !Task.isCancelled else {
                return false
            }
            let current = await authorizationState()
            return current.isProtectedDataAvailable
                && !current.isAppLocked
                && current.lockGeneration == expectedLockGeneration
        }
        if await isPairing() {
            return .failed(.busyPairing)
        }
        let liveHosts: [PairedHostRecord]
        do {
            liveHosts = try await loadHosts()
        } catch {
            return .failed(.keychainLocked)
        }
        if let blocked = await checkAuthorizationError(expectedGeneration: expectedLockGeneration) {
            return .failed(blocked)
        }
        guard let record = liveHosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            await onHostMissing()
            return .failed(.hostNotFound)
        }
        guard await isHostFullControl(record, liveHosts) else {
            return .failed(.viewOnlyPairing)
        }
        let identityKey: NoisePrivateKey
        do {
            guard let existingKey = try await loadIdentityKey() else {
                return .failed(.authFailed)
            }
            identityKey = existingKey
        } catch {
            return .failed(.keychainLocked)
        }
        guard let hostPublicKey = try? record.noisePublicKey() else {
            return .failed(.authFailed)
        }
        if let blocked = await checkAuthorizationError(expectedGeneration: expectedLockGeneration) {
            return .failed(blocked)
        }
        let outcome = await sendPowerAction(
            action,
            record,
            liveHosts,
            hostPublicKey,
            identityKey,
            canSendPowerFrame
        )
        if case .cancelled = outcome {
            let blocked = await checkAuthorizationError(expectedGeneration: expectedLockGeneration) ?? .appLocked
            return .failed(blocked)
        }
        return await finalizeOutcome(outcome, hostID: hostID, hostName: record.hostName, action: action)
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
        case .tierRestricted:
            .failed(.tierRestricted)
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

    @MainActor
    static func makeLiveFallback() -> Self {
        let hostStore = PairedHostStore()
        let identityStore = ClientIdentityStore()
        let authStore = CloudflareAuthStore()
        let entitlementAdapter = StoreKitEntitlementAdapter()
        let snapshotStore = WidgetSnapshotStoreRegistry.activeStore()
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
            isPairing: { false },
            loadHosts: { try await hostStore.loadHosts() },
            loadIdentityKey: { try identityStore.loadExistingStaticKey() },
            isHostFullControl: { host, allHosts in
                let snapshot = await entitlementAdapter.verifyEntitlement()
                return snapshot.accessLevel(for: host, in: allHosts) == .fullControl
            },
            sendPowerAction: { action, record, allHosts, hostPublicKey, clientKey, canSendPowerFrame in
                let snapshot = await entitlementAdapter.verifyEntitlement()
                let allowance = snapshot.hostAllowance(forHostPublicKeyHex: record.publicKeyHex, in: allHosts)
                let tailnetLease = FallbackBackgroundTailnetLease(hostStore: hostStore)
                let client = ShortPowerActionClient(
                    clientStaticKey: clientKey,
                    tailnetDialEndpoint: { route in
                        await tailnetLease.dialEndpoint(for: route)
                    },
                    cloudflareAuthProvider: { route in
                        if case let .cloudflareNamedTunnel(hostname) = route {
                            return await authStore.auth(forHostname: hostname)
                        }
                        return .none
                    }
                )
                let outcome = await client.sendPowerAction(
                    action,
                    routes: record.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: allowance,
                    canSendPowerFrame: canSendPowerFrame
                )
                await Task {
                    await tailnetLease.end()
                }.value
                return outcome
            },
            updatePowerStateSnapshot: { hostID, powerState, nowUnixSeconds in
                await FallbackWidgetSnapshotSerializer.shared.updatePowerState(
                    hostID: hostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds,
                    hostStore: hostStore,
                    snapshotStore: snapshotStore,
                    reloadTimelines: { WorkspaceStore.defaultReloadWidgetTimelines() }
                )
            },
            clock: { Int64(Date().timeIntervalSince1970) },
            onHostMissing: {}
        )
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
        switch error {
        case .appLocked:
            "Unlock Vetro before running power actions."
        case .keychainLocked:
            "Unlock this device to access paired Hosts."
        case .busyPairing:
            "Finish pairing before running a Host power action."
        case .hostNotFound:
            "\(hostName) is no longer paired."
        case .viewOnlyPairing, .hostViewOnly:
            "Power actions require full control."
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
        case .tierRestricted:
            "Remote power actions require Vetro Personal."
        case .authFailed, .peerDeniedByHost:
            "Pair \(hostName) again to run power actions."
        case .replyUncertain:
            action == .lock
                ? "Sent lock request to \(hostName), but did not receive confirmation."
                : "Sent sleep request to \(hostName), but did not receive confirmation."
        case .unreachable:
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
        .result(dialog: IntentDialog("Wake on local network is coming soon for \(host.displayName)."))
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

private actor FallbackBackgroundTailnetLease {
    private let hostStore: PairedHostStore
    private var tailnet: ClientTailnet?
    private var openEndpoints: [QuicDialEndpoint] = []

    init(hostStore: PairedHostStore) {
        self.hostStore = hostStore
    }

    func dialEndpoint(for route: TailnetRoute) async -> QuicDialEndpoint? {
        guard let node = await startIfPermitted() else {
            return nil
        }
        let savedNodeID = await (try? hostStore.loadHosts())?
            .first { $0.tailnetRoute == route }?
            .stableNodeID
            .flatMap { try? TailnetStableNodeID(validating: $0) }
        guard let endpoint = await node.dialEndpoint(for: route, stableNodeID: savedNodeID) else {
            return nil
        }
        openEndpoints.append(endpoint)
        return endpoint
    }

    func end() async {
        guard let node = tailnet else {
            return
        }
        let endpoints = openEndpoints
        openEndpoints = []
        tailnet = nil
        for endpoint in endpoints {
            await node.closeDialEndpoint(endpoint)
        }
        try? await node.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)
    }

    private func startIfPermitted() async -> ClientTailnet? {
        if let tailnet {
            return tailnet
        }
        guard let node = await MainActor.run(body: { () -> ClientTailnet? in
            let settings = ClientTailnetSettings()
            guard settings.isRemoteAccessOn, settings.hasStoredSignIn else {
                return nil
            }
            return ClientAppBootstrap.makeClientTailnet(settings: settings)
        }) else {
            return nil
        }
        tailnet = node
        do {
            try await node.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
        } catch {
            return nil
        }
        let deadline = ContinuousClock.now + .seconds(3.0)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if (try? await node.statusSnapshot()) != nil {
                return node
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return (try? await node.statusSnapshot()) != nil ? node : nil
    }
}

private actor FallbackWidgetSnapshotSerializer {
    static let shared = FallbackWidgetSnapshotSerializer()

    func updatePowerState(
        hostID: UUID,
        powerState: WidgetHostPowerState,
        nowUnixSeconds: Int64,
        hostStore: PairedHostStore,
        snapshotStore: WidgetSnapshotStore,
        reloadTimelines: @Sendable () -> Void
    ) async {
        let liveHosts: [PairedHostRecord]
        do {
            liveHosts = try await hostStore.loadHosts()
        } catch {
            return
        }
        guard liveHosts.contains(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            try? snapshotStore.removeHost(id: hostID, nowUnixSeconds: nowUnixSeconds)
            reloadTimelines()
            return
        }
        do {
            try snapshotStore.updatePowerStateSnapshot(
                hostID: hostID,
                powerState: powerState,
                nowUnixSeconds: nowUnixSeconds
            )
            reloadTimelines()
        } catch {
            return
        }
    }
}
