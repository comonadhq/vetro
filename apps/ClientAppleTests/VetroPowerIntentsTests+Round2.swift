import AppIntents
import CoreProtocol
import CryptoKit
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

    @Test("Background power intent waits for Tailnet runtime running state when driver starts between polls")
    func backgroundPowerIntentWaitsForRuntimeRunningStateBetweenPolls() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let startingStatus = TailnetNodeStatus(
            backendState: .starting,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )
        let runningStatus = try signedInClientStatus()
        let driver = DelayedStartTailnetDriver(
            statuses: [startingStatus, runningStatus],
            steadyStatus: runningStatus
        )
        let (store, hostID) = try await makeColdBackgroundTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeDelayedTailnet(driver: driver),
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

        let fallbackDriver = DelayedStartTailnetDriver(
            statuses: [startingStatus, runningStatus],
            steadyStatus: runningStatus
        )
        let fallbackTailnet = makeDelayedTailnet(driver: fallbackDriver)
        let fallbackLease = FallbackBackgroundTailnetLease(
            hostStore: store.hostStore,
            makeTailnet: { fallbackTailnet }
        )
        let route = try TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net")
        let fallbackEndpoint = await fallbackLease.dialEndpoint(for: route)
        #expect(fallbackEndpoint?.host == "127.0.0.1")
        await fallbackLease.end()
        #expect(await fallbackDriver.openNodeSockets == 0)
    }

    private func makeDelayedTailnet(driver: DelayedStartTailnetDriver) -> ClientTailnet {
        ClientTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
                stateDirectory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("tailnet-delayed-\(UUID().uuidString)"),
                stateKey: SymmetricKey(size: .bits256)
            )
        )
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

actor DelayedStartTailnetDriver: TailnetNodeDriver {
    private var queuedStatuses: [TailnetNodeStatus]
    private let steadyStatus: TailnetNodeStatus
    private(set) var openNodeSockets = 0

    init(statuses: [TailnetNodeStatus], steadyStatus: TailnetNodeStatus) {
        queuedStatuses = statuses
        self.steadyStatus = steadyStatus
    }

    func start(_: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        if !queuedStatuses.isEmpty {
            return queuedStatuses.removeFirst()
        }
        return steadyStatus
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {}
    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("Client serves no whois")
    }

    func ping(_: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        .reply(latency: .milliseconds(5))
    }

    func logout() async throws(TailnetDriverError) {}

    func stop() async {
        openNodeSockets = 0
    }

    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("Client runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? {
        nil
    }

    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}

    func openPacketPath(to _: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        openNodeSockets += 1
        return 50001
    }

    func closePacketPath(port _: UInt16) async {
        if openNodeSockets > 1 {
            openNodeSockets -= 1
        }
    }

    func closeRelays() async {}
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
        try await makeColdBackgroundTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeTestClientTailnet(driver: driver),
            entitlementMode: entitlementMode
        )
    }

    func makeColdBackgroundTailnetStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        tailnet: ClientTailnet,
        entitlementMode: EntitlementMode
    ) async throws -> (WorkspaceStore, UUID) {
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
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
