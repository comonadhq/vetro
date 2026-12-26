import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
import UIKit

struct FallbackPowerDependencies {
    let authorizationState: @Sendable () async -> PowerAuthorizationState
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let authStore: CloudflareAuthStore
    let entitlementAdapter: StoreKitEntitlementAdapter
    let snapshotStore: WidgetSnapshotStore
    let reloadTimelines: @Sendable () -> Void
    let shortPowerSender: OSSurfacePowerCoordinator.ShortPowerActionSender?
    var nearbyMacs: NearbyMacUpdates?
    var deviceLock = DeviceLockWatch()
    var forgetLeftOpenMac: @Sendable (String) -> Void = {
        StartPreference.forgetLeftOpenMac($0, in: .standard)
    }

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
            authStore: CloudflareAuthStore(),
            entitlementAdapter: StoreKitEntitlementAdapter(),
            snapshotStore: WidgetSnapshotStoreRegistry.activeStore(),
            reloadTimelines: { WorkspaceStore.defaultReloadWidgetTimelines() },
            shortPowerSender: nil,
            nearbyMacs: BonjourDiscoveryBrowser.updates
        )
    }
}

extension OSSurfacePowerCoordinator {
    @MainActor
    static func makeLiveFallback(dependencies: FallbackPowerDependencies = .live()) -> Self {
        let hostStore = dependencies.hostStore
        let identityStore = dependencies.identityStore
        let authStore = dependencies.authStore
        let entitlementAdapter = dependencies.entitlementAdapter
        let snapshotStore = dependencies.snapshotStore
        let reloadTimelines = dependencies.reloadTimelines
        let forgetLeftOpenMac = dependencies.forgetLeftOpenMac
        let send = dependencies.shortPowerSender ?? makeLiveFallbackSender(
            hostStore: hostStore,
            authStore: authStore,
            nearbyMacs: dependencies.nearbyMacs
        )
        return Self(
            authorizationState: dependencies.authorizationState,
            isPairing: { false },
            loadHosts: { try await hostStore.loadHosts() },
            loadIdentityKey: { try identityStore.loadExistingStaticKey() },
            hasPlan: { await entitlementAdapter.hasPlan() },
            sendPowerAction: { action, record, hostPublicKey, clientKey, canSendPowerFrame in
                let outcome = await send(action, record, hostPublicKey, clientKey, canSendPowerFrame)
                if action == .sleep, outcome.mayHaveSlept {
                    forgetLeftOpenMac(record.publicKeyHex)
                }
                return outcome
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
            onHostMissing: {},
            deviceLock: dependencies.deviceLock
        )
    }

    private static func makeLiveFallbackSender(
        hostStore: PairedHostStore,
        authStore: CloudflareAuthStore,
        nearbyMacs: NearbyMacUpdates?
    ) -> ShortPowerActionSender {
        { action, record, hostPublicKey, clientKey, canSendPowerFrame in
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
                },
                nearbyMacs: nearbyMacs
            )
            let hasTailscaleSignIn = await MainActor.run { ClientTailnetSettings().hasStoredSignIn }
            let outcome = await client.sendPowerAction(
                action,
                routes: record.routesInUse(hasTailscaleSignIn: hasTailscaleSignIn),
                hostPublicKey: hostPublicKey,
                canSendPowerFrame: canSendPowerFrame
            )
            await Task { await tailnetLease.end(waitSeconds: 0.25) }.value
            return outcome
        }
    }
}

struct PowerSnapshotWriteRequest: Sendable {
    let hostID: UUID
    let powerState: WidgetHostPowerState
    let nowUnixSeconds: Int64
}

final class WidgetSnapshotWriteCoordinator: Sendable {
    static let shared = WidgetSnapshotWriteCoordinator()

    private let tail = Mutex<Task<Void, Never>?>(nil)

    func enqueue(_ operation: @escaping @Sendable () async -> Void) async {
        let task = tail.withLock { previous -> Task<Void, Never> in
            let prior = previous
            let next = Task {
                await prior?.value
                await operation()
            }
            previous = next
            return next
        }
        await task.value
    }

    func updatePowerState(
        _ update: PowerSnapshotWriteRequest,
        hostStore: PairedHostStore,
        snapshotStore: WidgetSnapshotStore,
        reloadTimelines: @escaping @Sendable () -> Void
    ) async {
        await enqueue {
            let liveHosts: [PairedHostRecord]
            do {
                liveHosts = try await hostStore.loadHosts()
            } catch {
                return
            }
            guard liveHosts.contains(where: {
                WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == update.hostID
            }) else {
                try? snapshotStore.removeHost(id: update.hostID, nowUnixSeconds: update.nowUnixSeconds)
                try? WidgetMacStatusStore(backend: snapshotStore.backend).remove(update.hostID)
                reloadTimelines()
                return
            }
            do {
                try snapshotStore.updatePowerStateSnapshot(
                    hostID: update.hostID,
                    powerState: update.powerState,
                    nowUnixSeconds: update.nowUnixSeconds
                )
                reloadTimelines()
            } catch {
                return
            }
        }
    }
}

actor FallbackBackgroundTailnetLease {
    private let hostStore: PairedHostStore
    private let makeTailnet: (@MainActor @Sendable () -> ClientTailnet?)?
    private var tailnet: ClientTailnet?
    private var startApplyTask: Task<Void, Never>?
    private var shutdownTask: Task<Void, Never>?
    private var openEndpoints: [QuicDialEndpoint] = []

    init(
        hostStore: PairedHostStore,
        makeTailnet: (@MainActor @Sendable () -> ClientTailnet?)? = nil
    ) {
        self.hostStore = hostStore
        self.makeTailnet = makeTailnet
    }

    func dialEndpoint(for route: TailnetRoute) async -> QuicDialEndpoint? {
        guard let node = await startIfPermitted() else {
            return nil
        }
        let savedNodeID = await (try? hostStore.loadHosts())?.stableNodeID(for: route)
        guard let endpoint = await node.dialEndpoint(for: route, stableNodeID: savedNodeID) else {
            return nil
        }
        openEndpoints.append(endpoint)
        return endpoint
    }

    func end(waitSeconds: TimeInterval = 0.25) async {
        guard let node = tailnet else {
            return
        }
        let endpoints = openEndpoints
        let priorApply = startApplyTask
        openEndpoints = []
        tailnet = nil
        startApplyTask = nil
        let cleanup = Task<Void, Never> {
            await priorApply?.value
            for endpoint in endpoints {
                await node.closeDialEndpoint(endpoint)
            }
            try? await node.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)
        }
        shutdownTask = cleanup
        _ = await BoundedTaskWait.awaitTask(cleanup, until: ContinuousClock.now + .seconds(waitSeconds))
    }

    func awaitScheduledShutdown() async {
        await shutdownTask?.value
    }

    private func startIfPermitted() async -> ClientTailnet? {
        let deadline = ContinuousClock.now + .seconds(3.0)
        if let tailnet {
            guard await BoundedTaskWait.awaitTask(startApplyTask, until: deadline) else {
                return nil
            }
            return await tailnet.waitUntilRunning(until: deadline) ? tailnet : nil
        }
        let nodeFactory = makeTailnet
        guard let node = await MainActor.run(body: { () -> ClientTailnet? in
            if let nodeFactory {
                return nodeFactory()
            }
            let settings = ClientTailnetSettings()
            guard settings.isRemoteAccessOn, settings.hasStoredSignIn else {
                return nil
            }
            return ClientAppBootstrap.makeClientTailnet(settings: settings)
        }) else {
            return nil
        }
        tailnet = node
        let applyResult = Mutex<Bool>(false)
        let applyTask = Task<Void, Never> {
            do {
                try await node.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
                applyResult.withLock { $0 = true }
            } catch {
                applyResult.withLock { $0 = false }
            }
        }
        startApplyTask = applyTask
        guard await BoundedTaskWait.awaitTask(applyTask, until: deadline),
              applyResult.withLock({ $0 })
        else {
            return nil
        }
        return await node.waitUntilRunning(until: deadline) ? node : nil
    }
}

enum BoundedTaskWait {
    static func awaitTask(
        _ task: Task<Void, Never>?,
        until deadline: ContinuousClock.Instant
    ) async -> Bool {
        guard !Task.isCancelled, ContinuousClock.now < deadline else {
            return false
        }
        guard let task else {
            return true
        }
        let gate = BoundedWaitGate()
        let observer = Task {
            await task.value
            gate.resume(with: true)
        }
        let timer = Task {
            try? await Task.sleep(until: deadline)
            gate.resume(with: false)
        }
        let completed = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.install(continuation)
            }
        } onCancel: {
            observer.cancel()
            timer.cancel()
            gate.resume(with: false)
        }
        timer.cancel()
        observer.cancel()
        return completed && !Task.isCancelled && ContinuousClock.now < deadline
    }
}

private final class BoundedWaitGate: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Bool, Never>?
        var result: Bool?
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        let immediate = state.withLock { current -> Bool? in
            if let result = current.result {
                return result
            }
            current.continuation = continuation
            return nil
        }
        if let immediate {
            continuation.resume(returning: immediate)
        }
    }

    func resume(with value: Bool) {
        let continuation = state.withLock { current -> CheckedContinuation<Bool, Never>? in
            guard current.result == nil else {
                return nil
            }
            current.result = value
            let waiting = current.continuation
            current.continuation = nil
            return waiting
        }
        continuation?.resume(returning: value)
    }
}
