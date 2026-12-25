import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import UIKit

extension WorkspaceStore {
    func refreshHostStatus(hostID: UUID) async {
        if let running = productivity.statusRefreshes[hostID] {
            await running.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self, let change = await self.readHostStatus(hostID: hostID) else {
                return
            }
            await self.saveHostStatus(change, hostID: hostID)
        }
        productivity.statusRefreshes[hostID] = task
        await task.value
        productivity.statusRefreshes[hostID] = nil
    }

    func saveStatusOfConnectedHost(_ snapshot: HostResourceSnapshot, hasLoad: Bool) {
        guard let publicKeyHex = activeConnectedHostPublicKeyHex else {
            return
        }
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
        let now = clock()
        let record = WidgetMacStatusStore(backend: widgetSnapshotStore.backend).record(for: hostID)
        let refresh = productivity.statusRefreshes[hostID]
        guard refresh != nil || record.takesSample(at: now) else {
            return
        }
        refresh?.cancel()
        let reading = WidgetMacReading(snapshot, hasLoad: hasLoad, readAtUnixSeconds: now)
        Task { @MainActor [weak self] in
            await self?.saveHostStatus(.reading(reading), hostID: hostID)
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
            findNearby: { [searchNearbyMacs] in
                for await macs in searchNearbyMacs() {
                    if let mac = record.discovered(in: macs) {
                        return mac
                    }
                }
                return nil
            },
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

extension WidgetMacReading {
    init(_ snapshot: HostResourceSnapshot, hasLoad: Bool = true, readAtUnixSeconds: Int64) {
        self.init(
            processorPermille: hasLoad ? snapshot.cpuUsagePermille : nil,
            memoryAvailableBytes: snapshot.memoryAvailableBytes,
            diskAvailableBytes: snapshot.diskAvailableBytes,
            diskTotalBytes: snapshot.diskTotalBytes,
            batteryPercent: snapshot.battery?.percent,
            isCharging: snapshot.battery?.isCharging ?? false,
            readAtUnixSeconds: readAtUnixSeconds
        )
    }
}

extension WidgetMacStatusRecord.Change {
    init(_ answer: HostStatusAnswer, atUnixSeconds: Int64) {
        self = switch answer {
        case let .reading(snapshot):
            .reading(WidgetMacReading(snapshot, readAtUnixSeconds: atUnixSeconds))
        case .noAnswer: .noAnswer(atUnixSeconds: atUnixSeconds)
        case .removedFromHost: .refused(.removedFromHost, atUnixSeconds: atUnixSeconds)
        case .hostTooOld: .refused(.hostTooOld, atUnixSeconds: atUnixSeconds)
        case .otherVersion: .refused(.otherVersion, atUnixSeconds: atUnixSeconds)
        }
    }
}
