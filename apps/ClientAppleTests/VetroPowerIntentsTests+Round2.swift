import AppIntents
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

extension VetroPowerIntentsTests {
    @Test("Deferred Control Center power request survives activation and Face ID prompt until unlock")
    func deferredControlCenterPowerSurvivesActivationAndPromptUntilUnlock() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let (enteredAuth, enteredAuthCont) = AsyncStream<Void>.makeStream()
        let (finishAuth, finishAuthCont) = AsyncStream<BiometricAuthOutcome>.makeStream()
        let authPort = ControlledBiometricAuthPort(
            onAuthenticate: {
                enteredAuthCont.yield()
                for await outcome in finishAuth {
                    return outcome
                }
                return .cancelled
            }
        )
        let fixture = try await makeColdLockedPowerFixture(
            hostKey: hostKey,
            clientKey: clientKey,
            authPort: authPort
        )
        defer { fixture.tearDown() }

        let sentActions = Mutex<[PowerActionKind]>([])
        fixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            sentActions.withLock { $0.append(request.action) }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let deferred = await fixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: fixture.hostID, action: .lock, source: .controlCenter)
        )
        #expect(deferred == .deferred)
        #expect(fixture.store.pendingControlCenterPowerRequest?.hostID == fixture.hostID)

        _ = fixture.store.applyScenePhaseChangeSynchronously(.active)
        #expect(fixture.store.faceIDLockController.isLocked)
        #expect(fixture.store.pendingControlCenterPowerRequest?.hostID == fixture.hostID)
        #expect(sentActions.withLock { $0 }.isEmpty)

        let unlockTask = Task { @MainActor in
            await fixture.store.unlockWithFaceID()
        }
        for await _ in enteredAuth {
            break
        }
        _ = fixture.store.applyScenePhaseChangeSynchronously(.inactive)
        #expect(fixture.store.pendingControlCenterPowerRequest?.hostID == fixture.hostID)

        finishAuthCont.yield(.authenticated)
        _ = await unlockTask.value
        _ = fixture.store.applyScenePhaseChangeSynchronously(.active)
        await fixture.store.controlCenterPowerTask?.value
        #expect(sentActions.withLock { $0 } == [.lock])

        await assertBiometricCancelClearsDeferredControlCenterPower(
            fixture: fixture,
            enteredAuth: enteredAuth,
            finishAuthCont: finishAuthCont
        )
        #expect(sentActions.withLock { $0 } == [.lock])
    }

    private func assertBiometricCancelClearsDeferredControlCenterPower(
        fixture: PowerIntentFixture,
        enteredAuth: AsyncStream<Void>,
        finishAuthCont: AsyncStream<BiometricAuthOutcome>.Continuation
    ) async {
        _ = fixture.store.applyScenePhaseChangeSynchronously(.background)
        let secondDeferred = await fixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: fixture.hostID, action: .sleep, source: .controlCenter)
        )
        #expect(secondDeferred == .deferred)
        _ = fixture.store.applyScenePhaseChangeSynchronously(.active)
        #expect(fixture.store.pendingControlCenterPowerRequest?.hostID == fixture.hostID)
        let cancelTask = Task { @MainActor in
            await fixture.store.unlockWithFaceID()
        }
        for await _ in enteredAuth {
            break
        }
        finishAuthCont.yield(.cancelled)
        _ = await cancelTask.value
        #expect(fixture.store.pendingControlCenterPowerRequest == nil)
    }

    @Test("Cancelling a Shortcut caller task aborts the tracked power send before frame transmission")
    func cancellingCallerTaskAbortsInFlightPowerSendBeforeFrameTransmit() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let fixture = try await makeStoreFixture(
            hostName: "Desk Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.25:51000"]
        )
        defer { fixture.tearDown() }

        let (enteredSend, enteredSendCont) = AsyncStream<Void>.makeStream()
        let (resumeSend, resumeSendCont) = AsyncStream<Void>.makeStream()
        let transmittedFrame = Mutex(false)
        fixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            enteredSendCont.yield()
            for await _ in resumeSend {
                break
            }
            guard !Task.isCancelled, await request.canSendPowerFrame() else {
                throw .powerActionCancelledByCaller
            }
            transmittedFrame.withLock { $0 = true }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let callerTask = Task { @MainActor in
            await fixture.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: fixture.hostID, action: .sleep, source: .appIntent)
            )
        }
        for await _ in enteredSend {
            break
        }
        callerTask.cancel()
        resumeSendCont.yield()
        let outcome = await callerTask.value

        #expect(transmittedFrame.withLock { $0 } == false)
        #expect(outcome == .failed(.appLocked))
        #expect(fixture.store.activePowerActionTasks.isEmpty)
    }

    @Test("Background power intent before any scene callback uses bounded Tailscale lease")
    func backgroundPowerIntentBeforeFirstSceneCallbackUsesBoundedTailnetLease() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let (store, hostID) = try await makeColdBackgroundTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            driver: driver,
            entitlementMode: .selfBuilt
        )
        let dialedHost = Mutex<String?>(nil)
        store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            dialedHost.withLock { $0 = host }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let outcome = await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .lock, source: .appIntent)
        )
        #expect(
            outcome == .succeeded(
                HostPowerUpdate(hostID: hostID, hostName: "Tailscale Mac", powerState: .locked)
            )
        )
        #expect(dialedHost.withLock { $0 } == "127.0.0.1")
        #expect(store.tailnetCommand == .stop)
        #expect(await driver.openNodeSockets == 0)
        #expect(await driver.calls.contains(.stop))

        let billingDriver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let (billingStore, billingHostID) = try await makeColdBackgroundTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            driver: billingDriver,
            entitlementMode: .storeKitManaged
        )
        billingStore.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let billingOutcome = await billingStore.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: billingHostID, action: .sleep, source: .appIntent)
        )
        #expect(
            billingOutcome == .succeeded(
                HostPowerUpdate(hostID: billingHostID, hostName: "Tailscale Mac", powerState: .asleep)
            )
        )
        #expect(billingStore.tailnetCommand == .stop)
        #expect(await billingDriver.openNodeSockets == 0)
    }
}

struct ControlledBiometricAuthPort: BiometricAuthPort {
    let onAuthenticate: @Sendable () async -> BiometricAuthOutcome

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        await onAuthenticate()
    }
}

extension VetroPowerIntentsTests {
    func makeColdLockedPowerFixture(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        authPort: any BiometricAuthPort
    ) async throws -> PowerIntentFixture {
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.25:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let prefs = InMemoryClientPreferenceBackend()
        prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: authPort,
                preferences: prefs,
                initialSceneState: .inactive
            ),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {},
            initialSceneActive: false
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        return PowerIntentFixture(
            store: store,
            snapshotStore: snapshotStore,
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostKey.publicKey.hexString)
        )
    }

    func makeColdBackgroundTailnetStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        driver: RecordingTailnetNodeDriver,
        entitlementMode: EntitlementMode
    ) async throws -> (WorkspaceStore, UUID) {
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let tailnet = makeTestClientTailnet(driver: driver)
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let hostRecord = PairedHostRecord(
            hostName: "Tailscale Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: hostNodeID.rawValue
        )
        try await hostStore.saveHost(hostRecord)
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: entitlementMode,
                billingClient: billing
            ),
            faceIDLockController: FaceIDLockController(
                preferences: InMemoryClientPreferenceBackend(),
                initialSceneState: .inactive
            ),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {},
            initialSceneActive: false
        )
        return (store, WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostRecord.publicKeyHex))
    }
}
