import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

enum PowerPipelineEffect: Equatable, Sendable {
    case loadHosts
    case loadIdentity
    case sendPower(PowerActionKind)
    case saveSnapshot(WidgetHostPowerState)
    case buildTimeline(Int)
}

final class PowerEffectTrace: Sendable {
    private let storage = Mutex<[PowerPipelineEffect]>([])

    func record(_ effect: PowerPipelineEffect) {
        storage.withLock { $0.append(effect) }
    }

    var items: [PowerPipelineEffect] {
        storage.withLock { $0 }
    }
}

private func kleisliCompose<A: Sendable, B: Sendable, C: Sendable>(
    _ lhs: @escaping @Sendable (A) async -> Result<B, OSSurfacePowerError>,
    _ rhs: @escaping @Sendable (B) async -> Result<C, OSSurfacePowerError>
) -> @Sendable (A) async -> Result<C, OSSurfacePowerError> {
    { input in
        switch await lhs(input) {
        case let .success(mid):
            await rhs(mid)
        case let .failure(error):
            .failure(error)
        }
    }
}

private func purePowerValue<A: Sendable>(_ value: A) async -> Result<A, OSSurfacePowerError> {
    .success(value)
}

extension VetroPowerIntentsTests {
    static func assertLeftIdentityAndAssociativityLaws() async throws {
        try await verifyLeftIdentityLaw(appLocked: false, hostStatus: .done)
        try await verifyLeftIdentityLaw(appLocked: true, hostStatus: .done)
        try await verifyLeftIdentityLaw(appLocked: false, hostStatus: .refusedViewOnly)

        try await verifyAssociativityLaw(hostStatus: .done, snapshotWriteFails: false)
        try await verifyAssociativityLaw(hostStatus: .refusedViewOnly, snapshotWriteFails: false)
        try await verifyAssociativityLaw(hostStatus: .done, snapshotWriteFails: true)
    }

    static func assertRightIdentityLaws() async throws {
        try await verifyRightIdentityLaw(writeFails: false)
        try await verifyRightIdentityLaw(writeFails: true)
    }

    private static func verifyLeftIdentityLaw(
        appLocked: Bool,
        hostStatus: PowerActionStatus
    ) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Law Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.90:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
        let request = OSSurfacePowerRequest(hostID: hostID, action: .lock, source: .appIntent)

        let directTrace = PowerEffectTrace()
        let composedTrace = PowerEffectTrace()
        let directStep = makeCoordinatorStep(
            record: record,
            clientKey: clientKey,
            appLocked: appLocked,
            hostStatus: hostStatus,
            trace: directTrace
        )
        let composedStep = kleisliCompose(
            purePowerValue,
            makeCoordinatorStep(
                record: record,
                clientKey: clientKey,
                appLocked: appLocked,
                hostStatus: hostStatus,
                trace: composedTrace
            )
        )

        let directResult = await directStep(request)
        let composedResult = await composedStep(request)
        #expect(composedResult == directResult)
        #expect(composedTrace.items == directTrace.items)
    }

    private static func verifyRightIdentityLaw(writeFails: Bool) async throws {
        let hostID = UUID()
        let update = HostPowerUpdate(hostID: hostID, hostName: "Law Host", powerState: .locked)
        let directTrace = PowerEffectTrace()
        let composedTrace = PowerEffectTrace()

        let directStep = try makeSnapshotStep(
            hostID: hostID,
            writeFails: writeFails,
            trace: directTrace
        )
        let composedStep = try kleisliCompose(
            makeSnapshotStep(hostID: hostID, writeFails: writeFails, trace: composedTrace),
            purePowerValue
        )

        let directResult = await directStep(update)
        let composedResult = await composedStep(update)
        #expect(composedResult == directResult)
        #expect(composedTrace.items == directTrace.items)
    }

    private static func verifyAssociativityLaw(
        hostStatus: PowerActionStatus,
        snapshotWriteFails: Bool
    ) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Assoc Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.91:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
        let request = OSSurfacePowerRequest(hostID: hostID, action: .sleep, source: .appIntent)

        let leftTrace = PowerEffectTrace()
        let rightTrace = PowerEffectTrace()

        let leftStep1 = makeCoordinatorStep(
            record: record,
            clientKey: clientKey,
            appLocked: false,
            hostStatus: hostStatus,
            trace: leftTrace
        )
        let leftStep2 = try makeSnapshotStep(
            hostID: hostID,
            writeFails: snapshotWriteFails,
            trace: leftTrace
        )
        let leftStep3 = makeTimelineStep(trace: leftTrace)

        let rightStep1 = makeCoordinatorStep(
            record: record,
            clientKey: clientKey,
            appLocked: false,
            hostStatus: hostStatus,
            trace: rightTrace
        )
        let rightStep2 = try makeSnapshotStep(
            hostID: hostID,
            writeFails: snapshotWriteFails,
            trace: rightTrace
        )
        let rightStep3 = makeTimelineStep(trace: rightTrace)

        let leftGrouped = kleisliCompose(kleisliCompose(leftStep1, leftStep2), leftStep3)
        let rightGrouped = kleisliCompose(rightStep1, kleisliCompose(rightStep2, rightStep3))

        let leftResult = await leftGrouped(request)
        let rightResult = await rightGrouped(request)
        #expect(leftResult == rightResult)
        #expect(leftTrace.items == rightTrace.items)
    }

    private static func makeCoordinatorStep(
        record: PairedHostRecord,
        clientKey: NoisePrivateKey,
        appLocked: Bool,
        hostStatus: PowerActionStatus,
        trace: PowerEffectTrace
    ) -> @Sendable (OSSurfacePowerRequest) async -> Result<HostPowerUpdate, OSSurfacePowerError> {
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                trace.record(.sendPower(request.action))
                return PowerActionResult(requestID: request.requestID, action: request.action, status: hostStatus)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let coordinator = OSSurfacePowerCoordinator(
            authorizationState: {
                PowerAuthorizationState(
                    isAppLocked: appLocked,
                    lockGeneration: 0,
                    isProtectedDataAvailable: true
                )
            },
            isPairing: { false },
            loadHosts: {
                trace.record(.loadHosts)
                return [record]
            },
            loadIdentityKey: {
                trace.record(.loadIdentity)
                return clientKey
            },
            isHostFullControl: { _, _ in true },
            sendPowerAction: { action, hostRecord, _, hostPublicKey, _, canSendPowerFrame in
                await client.sendPowerAction(
                    action,
                    routes: hostRecord.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: .personal,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            updatePowerStateSnapshot: { _, _, _ in },
            clock: { 1_800_000_020 },
            onHostMissing: {}
        )
        return { request in
            let outcome = await coordinator.runPowerIntent(
                hostID: request.hostID,
                action: request.action.powerActionKind,
                source: request.source
            )
            switch outcome {
            case let .succeeded(update):
                return .success(update)
            case let .failed(error):
                return .failure(error)
            case .deferred:
                return .failure(.appLocked)
            }
        }
    }

    private static func makeSnapshotStep(
        hostID: UUID,
        writeFails: Bool,
        trace: PowerEffectTrace
    ) throws -> @Sendable (HostPowerUpdate) async -> Result<WidgetHostSnapshot, OSSurfacePowerError> {
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        let seed = WidgetHostSnapshot(
            id: hostID,
            displayName: "Law Host",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 1_800_000_000,
            updatedAtUnixSeconds: 1_800_000_000,
            powerStateUpdatedAtUnixSeconds: 1_800_000_000
        )
        try store.syncWidgetSnapshots(hosts: [seed], groups: [], nowUnixSeconds: 1_800_000_000)
        if writeFails {
            backend.setNextWriteError(.writeFailed("Simulated failure"))
        }
        return { update in
            trace.record(.saveSnapshot(update.powerState))
            do {
                try store.updatePowerStateSnapshot(
                    hostID: update.hostID,
                    powerState: update.powerState,
                    nowUnixSeconds: 1_800_000_020
                )
                guard let saved = try store.load().host(withID: update.hostID) else {
                    return .failure(.hostNotFound)
                }
                return .success(saved)
            } catch {
                return .failure(.hostFailed)
            }
        }
    }

    private static func makeTimelineStep(
        trace: PowerEffectTrace
    ) -> @Sendable (WidgetHostSnapshot) async -> Result<Int, OSSurfacePowerError> {
        { snapshot in
            let payload = WidgetSnapshotPayload(hosts: [snapshot], groups: [], updatedAtUnixSeconds: 1_800_000_020)
            let entries = WidgetHostTimelineBuilder.makeEntries(
                payload: payload,
                selectedID: snapshot.id,
                now: Date(timeIntervalSince1970: 1_800_000_050)
            )
            trace.record(.buildTimeline(entries.count))
            return .success(entries.count)
        }
    }
}
