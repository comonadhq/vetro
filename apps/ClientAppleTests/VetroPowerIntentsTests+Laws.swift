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
    case readSnapshot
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

final class PowerLawRecorder: Sendable {
    private struct State: Sendable {
        var hostResult: OSSurfacePowerExecutionResult?
        var firstStorageError: WidgetSnapshotError?
    }

    private let state = Mutex(State())

    func recordHostResult(_ result: OSSurfacePowerExecutionResult) {
        state.withLock { $0.hostResult = result }
    }

    func recordStorageError(_ error: WidgetSnapshotError) {
        state.withLock { current in
            if current.firstStorageError == nil {
                current.firstStorageError = error
            }
        }
    }

    var hostResult: OSSurfacePowerExecutionResult? {
        state.withLock { $0.hostResult }
    }

    var firstStorageError: WidgetSnapshotError? {
        state.withLock { $0.firstStorageError }
    }
}

private struct LawHostSeed {
    let record: PairedHostRecord
    let clientKey: NoisePrivateKey
    let hostID: UUID
}

private struct LawCoordinatorConfig {
    let seed: LawHostSeed
    let appLocked: Bool
    let hostStatus: PowerActionStatus
}

private struct PowerLawFixture {
    let store: WidgetSnapshotStore
    let trace: PowerEffectTrace
    let recorder: PowerLawRecorder
    let step: @Sendable (OSSurfacePowerRequest) async -> Result<HostPowerUpdate, OSSurfacePowerError>
}

private struct PowerLawObservation<Output: Equatable>: Equatable {
    let pipelineResult: Output
    let hostResult: OSSurfacePowerExecutionResult?
    let firstStorageError: WidgetSnapshotError?
    let orderedEffects: [PowerPipelineEffect]
    let savedSnapshot: WidgetHostSnapshot?
}

private func kleisliCompose<A: Sendable, B: Sendable, C: Sendable, E: Error>(
    _ lhs: @escaping @Sendable (A) async -> Result<B, E>,
    _ rhs: @escaping @Sendable (B) async -> Result<C, E>
) -> @Sendable (A) async -> Result<C, E> {
    { input in
        switch await lhs(input) {
        case let .success(mid):
            await rhs(mid)
        case let .failure(error):
            .failure(error)
        }
    }
}

private func pureResult<A: Sendable, E: Error>(_ value: A) async -> Result<A, E> {
    .success(value)
}

extension VetroPowerIntentsTests {
    static func assertLeftIdentityAndAssociativityLaws() async throws {
        try await verifyLeftIdentityLaw(appLocked: false, hostStatus: .done, snapshotWriteFails: false)
        try await verifyLeftIdentityLaw(appLocked: false, hostStatus: .done, snapshotWriteFails: true)
        try await verifyLeftIdentityLaw(appLocked: true, hostStatus: .done, snapshotWriteFails: false)
        try await verifyLeftIdentityLaw(appLocked: false, hostStatus: .refusedViewOnly, snapshotWriteFails: false)

        try await verifyAssociativityLaw(hostStatus: .done, snapshotWriteFails: false)
        try await verifyAssociativityLaw(hostStatus: .refusedViewOnly, snapshotWriteFails: false)
        try await verifyAssociativityLaw(hostStatus: .done, snapshotWriteFails: true)
    }

    static func assertRightIdentityLaws() async throws {
        try await verifySnapshotRightIdentityLaw(writeFails: false)
        try await verifySnapshotRightIdentityLaw(writeFails: true)
        try await verifyCoordinatorRightIdentityLaw(snapshotWriteFails: false)
        try await verifyCoordinatorRightIdentityLaw(snapshotWriteFails: true)
    }

    private static func verifyLeftIdentityLaw(
        appLocked: Bool,
        hostStatus: PowerActionStatus,
        snapshotWriteFails: Bool
    ) async throws {
        let seed = makeLawHostRecord()
        let request = OSSurfacePowerRequest(hostID: seed.hostID, action: .lock, source: .appIntent)
        let direct = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: appLocked,
            hostStatus: hostStatus,
            snapshotWriteFails: snapshotWriteFails
        )
        let composed = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: appLocked,
            hostStatus: hostStatus,
            snapshotWriteFails: snapshotWriteFails
        )
        let directObs = try await observeCoordinatorRun(
            fixture: direct,
            hostID: seed.hostID,
            run: { await direct.step(request) }
        )
        let composedStep = kleisliCompose(pureResult, composed.step)
        let composedObs = try await observeCoordinatorRun(
            fixture: composed,
            hostID: seed.hostID,
            run: { await composedStep(request) }
        )
        #expect(composedObs == directObs)
        if !appLocked, hostStatus == .done, snapshotWriteFails {
            #expect(directObs.hostResult == .succeeded(
                HostPowerUpdate(hostID: seed.hostID, hostName: seed.record.hostName, powerState: .locked)
            ))
            #expect(directObs.firstStorageError == .writeFailed("Simulated failure"))
            #expect(directObs.savedSnapshot?.powerState == .awake)
        }
    }

    private static func verifyCoordinatorRightIdentityLaw(snapshotWriteFails: Bool) async throws {
        let seed = makeLawHostRecord()
        let request = OSSurfacePowerRequest(hostID: seed.hostID, action: .sleep, source: .appIntent)
        let direct = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: false,
            hostStatus: .done,
            snapshotWriteFails: snapshotWriteFails
        )
        let composed = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: false,
            hostStatus: .done,
            snapshotWriteFails: snapshotWriteFails
        )
        let directObs = try await observeCoordinatorRun(
            fixture: direct,
            hostID: seed.hostID,
            run: { await direct.step(request) }
        )
        let composedStep = kleisliCompose(composed.step, pureResult)
        let composedObs = try await observeCoordinatorRun(
            fixture: composed,
            hostID: seed.hostID,
            run: { await composedStep(request) }
        )
        #expect(composedObs == directObs)
        if snapshotWriteFails {
            #expect(directObs.hostResult == .succeeded(
                HostPowerUpdate(hostID: seed.hostID, hostName: seed.record.hostName, powerState: .asleep)
            ))
            #expect(directObs.firstStorageError == .writeFailed("Simulated failure"))
            #expect(directObs.savedSnapshot?.powerState == .awake)
        }
    }

    private static func verifySnapshotRightIdentityLaw(writeFails: Bool) async throws {
        let hostID = UUID()
        let update = HostPowerUpdate(hostID: hostID, hostName: "Law Host", powerState: .locked)
        let directTrace = PowerEffectTrace()
        let composedTrace = PowerEffectTrace()
        let directStore = try makeSeededLawSnapshotStore(hostID: hostID, writeFails: writeFails)
        let composedStore = try makeSeededLawSnapshotStore(hostID: hostID, writeFails: writeFails)

        let directStep = makeDirectSnapshotWriteStep(store: directStore, trace: directTrace)
        let composedStep = kleisliCompose(
            makeDirectSnapshotWriteStep(store: composedStore, trace: composedTrace),
            pureResult
        )

        let directResult = await directStep(update)
        let composedResult = await composedStep(update)
        #expect(composedResult == directResult)
        #expect(composedTrace.items == directTrace.items)
        #expect(try composedStore.load().host(withID: hostID) == (directStore.load().host(withID: hostID)))
        if writeFails {
            #expect(directResult == .failure(.writeFailed("Simulated failure")))
            #expect(try directStore.load().host(withID: hostID)?.powerState == .awake)
        }
    }

    private static func verifyAssociativityLaw(
        hostStatus: PowerActionStatus,
        snapshotWriteFails: Bool
    ) async throws {
        let seed = makeLawHostRecord()
        let request = OSSurfacePowerRequest(hostID: seed.hostID, action: .sleep, source: .appIntent)
        let left = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: false,
            hostStatus: hostStatus,
            snapshotWriteFails: snapshotWriteFails
        )
        let right = try makeLiveCoordinatorFixture(
            seed: seed,
            appLocked: false,
            hostStatus: hostStatus,
            snapshotWriteFails: snapshotWriteFails
        )
        let leftGrouped = kleisliCompose(
            kleisliCompose(left.step, makeReadSnapshotStep(store: left.store, trace: left.trace)),
            makeTimelineStep(trace: left.trace)
        )
        let rightGrouped = kleisliCompose(
            right.step,
            kleisliCompose(
                makeReadSnapshotStep(store: right.store, trace: right.trace),
                makeTimelineStep(trace: right.trace)
            )
        )
        let leftObs = try await observeCoordinatorRun(fixture: left, hostID: seed.hostID) { await leftGrouped(request) }
        let rightObs = try await observeCoordinatorRun(fixture: right, hostID: seed.hostID) {
            await rightGrouped(request)
        }
        #expect(leftObs == rightObs)
        if hostStatus == .done, snapshotWriteFails {
            #expect(leftObs.hostResult == .succeeded(
                HostPowerUpdate(hostID: seed.hostID, hostName: seed.record.hostName, powerState: .asleep)
            ))
            #expect(leftObs.firstStorageError == .writeFailed("Simulated failure"))
            #expect(leftObs.savedSnapshot?.powerState == .awake)
            #expect(leftObs.orderedEffects == [
                .loadHosts, .loadIdentity, .sendPower(.sleep),
                .saveSnapshot(.asleep), .readSnapshot, .buildTimeline(2)
            ])
        }
    }

    private static func makeLawHostRecord() -> LawHostSeed {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Law Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.90:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        return LawHostSeed(
            record: record,
            clientKey: clientKey,
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
        )
    }

    private static func makeSeededLawSnapshotStore(
        hostID: UUID,
        writeFails: Bool
    ) throws -> WidgetSnapshotStore {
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
        return store
    }

    private static func makeLiveCoordinatorFixture(
        seed: LawHostSeed,
        appLocked: Bool,
        hostStatus: PowerActionStatus,
        snapshotWriteFails: Bool
    ) throws -> PowerLawFixture {
        let store = try makeSeededLawSnapshotStore(hostID: seed.hostID, writeFails: snapshotWriteFails)
        let trace = PowerEffectTrace()
        let recorder = PowerLawRecorder()
        let coordinator = makeLiveLawCoordinator(
            config: LawCoordinatorConfig(seed: seed, appLocked: appLocked, hostStatus: hostStatus),
            store: store,
            trace: trace,
            recorder: recorder
        )
        let step: @Sendable (OSSurfacePowerRequest) async -> Result<HostPowerUpdate, OSSurfacePowerError> = { req in
            let outcome = await coordinator.runPowerIntent(
                hostID: req.hostID,
                action: req.action.powerActionKind,
                source: req.source
            )
            recorder.recordHostResult(outcome)
            switch outcome {
            case let .succeeded(update):
                return .success(update)
            case let .failed(error):
                return .failure(error)
            case .deferred:
                return .failure(.appLocked)
            }
        }
        return PowerLawFixture(store: store, trace: trace, recorder: recorder, step: step)
    }

    private static func makeLiveLawCoordinator(
        config: LawCoordinatorConfig,
        store: WidgetSnapshotStore,
        trace: PowerEffectTrace,
        recorder: PowerLawRecorder
    ) -> OSSurfacePowerCoordinator {
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                trace.record(.sendPower(request.action))
                return PowerActionResult(
                    requestID: request.requestID,
                    action: request.action,
                    status: config.hostStatus
                )
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        return OSSurfacePowerCoordinator(
            authorizationState: {
                PowerAuthorizationState(
                    isAppLocked: config.appLocked,
                    lockGeneration: 0,
                    isProtectedDataAvailable: true
                )
            },
            isPairing: { false },
            loadHosts: {
                trace.record(.loadHosts)
                return [config.seed.record]
            },
            loadIdentityKey: {
                trace.record(.loadIdentity)
                return config.seed.clientKey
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
            updatePowerStateSnapshot: { updatedHostID, powerState, nowUnixSeconds in
                trace.record(.saveSnapshot(powerState))
                do {
                    try store.updatePowerStateSnapshot(
                        hostID: updatedHostID,
                        powerState: powerState,
                        nowUnixSeconds: nowUnixSeconds
                    )
                } catch let error as WidgetSnapshotError {
                    recorder.recordStorageError(error)
                } catch {
                    recorder.recordStorageError(.writeFailed(String(describing: error)))
                }
            },
            clock: { 1_800_000_020 },
            onHostMissing: {}
        )
    }

    private static func observeCoordinatorRun<Output: Equatable>(
        fixture: PowerLawFixture,
        hostID: UUID,
        run: () async -> Output
    ) async throws -> PowerLawObservation<Output> {
        let output = await run()
        return try PowerLawObservation(
            pipelineResult: output,
            hostResult: fixture.recorder.hostResult,
            firstStorageError: fixture.recorder.firstStorageError,
            orderedEffects: fixture.trace.items,
            savedSnapshot: fixture.store.load().host(withID: hostID)
        )
    }

    private static func makeDirectSnapshotWriteStep(
        store: WidgetSnapshotStore,
        trace: PowerEffectTrace
    ) -> @Sendable (HostPowerUpdate) async -> Result<WidgetHostSnapshot, WidgetSnapshotError> {
        { update in
            trace.record(.saveSnapshot(update.powerState))
            do {
                try store.updatePowerStateSnapshot(
                    hostID: update.hostID,
                    powerState: update.powerState,
                    nowUnixSeconds: 1_800_000_020
                )
                guard let saved = try store.load().host(withID: update.hostID) else {
                    return .failure(.corruptPayload("Missing host snapshot"))
                }
                return .success(saved)
            } catch let error as WidgetSnapshotError {
                return .failure(error)
            } catch {
                return .failure(.writeFailed(String(describing: error)))
            }
        }
    }

    private static func makeReadSnapshotStep(
        store: WidgetSnapshotStore,
        trace: PowerEffectTrace
    ) -> @Sendable (HostPowerUpdate) async -> Result<WidgetHostSnapshot, OSSurfacePowerError> {
        { update in
            trace.record(.readSnapshot)
            guard let saved = try? store.load().host(withID: update.hostID) else {
                return .failure(.hostNotFound)
            }
            return .success(saved)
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
