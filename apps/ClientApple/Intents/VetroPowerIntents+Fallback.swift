import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore
import UIKit

extension OSSurfacePowerCoordinator {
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
            sendPowerAction: makeLiveFallbackSender(
                hostStore: hostStore,
                authStore: authStore,
                entitlementAdapter: entitlementAdapter
            ),
            updatePowerStateSnapshot: { hostID, powerState, nowUnixSeconds in
                await FallbackWidgetSnapshotSerializer.shared.updatePowerState(
                    FallbackPowerSnapshotUpdate(
                        hostID: hostID,
                        powerState: powerState,
                        nowUnixSeconds: nowUnixSeconds
                    ),
                    hostStore: hostStore,
                    snapshotStore: snapshotStore,
                    reloadTimelines: { WorkspaceStore.defaultReloadWidgetTimelines() }
                )
            },
            clock: { Int64(Date().timeIntervalSince1970) },
            onHostMissing: {}
        )
    }

    private static func makeLiveFallbackSender(
        hostStore: PairedHostStore,
        authStore: CloudflareAuthStore,
        entitlementAdapter: StoreKitEntitlementAdapter
    ) -> ShortPowerActionSender {
        { action, record, allHosts, hostPublicKey, clientKey, canSendPowerFrame in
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
        }
    }
}

private struct FallbackPowerSnapshotUpdate: Sendable {
    let hostID: UUID
    let powerState: WidgetHostPowerState
    let nowUnixSeconds: Int64
}

actor FallbackBackgroundTailnetLease {
    private let hostStore: PairedHostStore
    private let makeTailnet: (@MainActor @Sendable () -> ClientTailnet?)?
    private var tailnet: ClientTailnet?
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
        do {
            try await node.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
        } catch {
            return nil
        }
        return await node.waitUntilRunning(timeoutSeconds: 3.0) ? node : nil
    }
}

private actor FallbackWidgetSnapshotSerializer {
    static let shared = FallbackWidgetSnapshotSerializer()

    func updatePowerState(
        _ update: FallbackPowerSnapshotUpdate,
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
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == update.hostID
        }) else {
            try? snapshotStore.removeHost(id: update.hostID, nowUnixSeconds: update.nowUnixSeconds)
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
