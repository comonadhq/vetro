import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import UIKit

struct ClientStatusRefresh {
    let task: Task<Void, Never>
    var keepsFailure: Bool
}

extension WorkspaceStore {
    func refreshHostStatus(hostID: UUID, keepsFailure: Bool = true) async {
        if let running = productivity.statusRefreshes[hostID] {
            productivity.statusRefreshes[hostID]?.keepsFailure = running.keepsFailure || keepsFailure
            await running.task.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self, let change = await self.readHostStatus(hostID: hostID) else {
                return
            }
            if change.hasReading || self.productivity.statusRefreshes[hostID]?.keepsFailure == true {
                await self.saveHostStatus(change, hostID: hostID)
            }
        }
        productivity.statusRefreshes[hostID] = ClientStatusRefresh(task: task, keepsFailure: keepsFailure)
        await task.value
        productivity.statusRefreshes[hostID] = nil
    }

    func refreshStatusOfConnectedHost() {
        guard let publicKeyHex = activeConnectedHostPublicKeyHex else {
            return
        }
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
        Task { @MainActor [weak self] in
            await self?.refreshHostStatus(hostID: hostID, keepsFailure: false)
        }
    }

    private func readHostStatus(hostID: UUID) async -> WidgetMacStatusRecord.Change? {
        guard isProtectedDataAvailable?() ?? UIApplication.shared.isProtectedDataAvailable,
              let hosts = try? await loadLiveHostsForPowerIntent()
        else {
            return nil
        }
        guard let record = hosts.first(where: {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID
        }) else {
            await syncWidgetSnapshotsSerialized()
            return nil
        }
        guard await hasPlanToStart() else {
            return .refused(.noPlan, atUnixSeconds: clock())
        }
        guard let identityKey = try? identityStore.loadExistingStaticKey(),
              let hostPublicKey = try? record.noisePublicKey()
        else {
            return nil
        }
        let answer = await askHostStatus(record: record, hostPublicKey: hostPublicKey, identityKey: identityKey)
        return Task.isCancelled ? nil : WidgetMacStatusRecord.Change(answer, atUnixSeconds: clock())
    }

    private func askHostStatus(
        record: PairedHostRecord,
        hostPublicKey: NoisePublicKey,
        identityKey: NoisePrivateKey
    ) async -> HostStatusAnswer {
        if let hostStatusOverride {
            return await hostStatusOverride(record)
        }
        let dials = makeTailnetDials()
        let lease = PowerLeaseFlag()
        let authStore = cloudflareAuthStore
        let client = HostStatusClient(
            clientStaticKey: identityKey,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { [weak self] route in
                guard await self?.prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: lease) != false else {
                    return nil
                }
                return await dials.dialEndpoint(for: route)
            },
            cloudflareAuthProvider: { route in
                guard case let .cloudflareNamedTunnel(hostname) = route else {
                    return .none
                }
                return await authStore.auth(forHostname: hostname)
            }
        )
        let answer = await client.readStatus(
            routes: record.routesInUse(hasTailscaleSignIn: tailnetSettings.hasStoredSignIn),
            hostPublicKey: hostPublicKey
        )
        await dials.end()
        if lease.takeIfAcquired() {
            await endBackgroundTailnetPowerLease()
        }
        return answer
    }

    private func saveHostStatus(_ change: WidgetMacStatusRecord.Change, hostID: UUID) async {
        let snapshots = widgetSnapshotStore
        let store = WidgetMacStatusStore(backend: snapshots.backend)
        let reload = onReloadWidgetTimelines
        await WidgetSnapshotWriteCoordinator.shared.enqueue {
            if snapshots.loadRecovering().host(withID: hostID) != nil,
               (try? store.apply(change, to: hostID)) != nil {
                reload()
            }
        }
    }
}

extension WidgetMacStatusRecord.Change {
    var hasReading: Bool {
        if case .reading = self { true } else { false }
    }

    init(_ answer: HostStatusAnswer, atUnixSeconds: Int64) {
        self = switch answer {
        case let .reading(snapshot):
            .reading(WidgetMacReading(
                processorPermille: snapshot.cpuUsagePermille,
                memoryAvailableBytes: snapshot.memoryAvailableBytes,
                diskAvailableBytes: snapshot.diskAvailableBytes,
                diskTotalBytes: snapshot.diskTotalBytes,
                batteryPercent: snapshot.battery?.percent,
                isCharging: snapshot.battery?.isCharging ?? false,
                readAtUnixSeconds: atUnixSeconds
            ))
        case .noAnswer: .noAnswer(atUnixSeconds: atUnixSeconds)
        case .removedFromHost: .refused(.removedFromHost, atUnixSeconds: atUnixSeconds)
        case .hostTooOld: .refused(.hostTooOld, atUnixSeconds: atUnixSeconds)
        case .otherVersion: .refused(.otherVersion, atUnixSeconds: atUnixSeconds)
        }
    }
}
