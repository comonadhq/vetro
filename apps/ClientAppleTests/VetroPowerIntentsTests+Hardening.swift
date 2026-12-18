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
    @Test("Control Center power widget requires explicit Host selection")
    func controlCenterPowerWidgetRequiresExplicitHostSelection() throws {
        let alpha = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Alpha Mac",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 100,
            updatedAtUnixSeconds: 100
        )
        let studio = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Studio Mac",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 100,
            updatedAtUnixSeconds: 100
        )
        let payload = WidgetSnapshotPayload(hosts: [alpha, studio], groups: [], updatedAtUnixSeconds: 100)
        #expect(payload.resolveExplicitHost(selectedID: nil) == nil)
        #expect(payload.resolveExplicitHost(selectedID: studio.id) == studio)
        #expect(payload.resolveExplicitHost(selectedID: UUID()) == nil)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let controlSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroControlCenterWidget.swift"),
            encoding: .utf8
        )
        let powerRange = try #require(controlSource.range(of: "struct VetroControlCenterPowerValueProvider"))
        let powerSection = String(controlSource[powerRange.lowerBound...])
        #expect(powerSection.contains("resolveExplicitHost(selectedID: configuration.host?.id)"))
        #expect(!powerSection.contains("resolveConfiguredHost"))
        #expect(powerSection.contains(".disabled(value.host == nil)"))
    }

    @Test("Small and medium Home Screen widgets expose authenticated Lock and Sleep buttons")
    func smallAndMediumWidgetsExposeAuthenticatedPowerButtons() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let widgetSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroHostWidget.swift"),
            encoding: .utf8
        )
        let smallRange = try #require(widgetSource.range(of: "private var systemSmallView: some View"))
        let mediumRange = try #require(widgetSource.range(of: "private var systemMediumView: some View"))
        let smallSection = String(widgetSource[smallRange.lowerBound ..< mediumRange.lowerBound])
        let mediumSection = String(widgetSource[mediumRange.lowerBound...])

        #expect(smallSection.contains("powerActionButtons(for: powerTarget)"))
        #expect(smallSection.contains(".widgetURL(primaryLaunchURL)"))
        #expect(mediumSection.contains("powerActionButtons(for: powerTarget)"))
        #expect(mediumSection.contains("Link(destination: WidgetLaunchRoute.url(for: .host(host.id)))"))
        #expect(widgetSource.contains("RunHostPowerControlIntent(host: entity, action: .lock)"))
        #expect(widgetSource.contains("RunHostPowerControlIntent(host: entity, action: .sleep)"))
        #expect(RunHostPowerControlIntent.authenticationPolicy == .requiresAuthentication)

        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let received = Mutex<[PowerActionKind]>([])
        let fixture = try await makeStoreFixture(
            hostName: "Desk Mac",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.25:51000"]
        )
        defer { fixture.tearDown() }
        fixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            received.withLock { $0.append(request.action) }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let entity = WidgetHostEntity(id: fixture.hostID, displayName: "Desk Mac")
        _ = try await RunHostPowerControlIntent(host: entity, action: .lock).perform()
        _ = try await RunHostPowerControlIntent(host: entity, action: .sleep).perform()
        #expect(received.withLock { $0 } == [.lock, .sleep])
        #expect(fixture.store.connectionState == .disconnected)
    }

    @Test("Locking the app mid-flight cancels pending power sends before frame transmission")
    func lockingAppMidFlightCancelsPendingPowerSend() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        try await assertAppLockCancelsMidFlightSend(hostKey: hostKey, clientKey: clientKey)
        try await assertProtectedDataUnavailableCancelsMidFlightSend(hostKey: hostKey, clientKey: clientKey)
        await assertLockGenerationChangeCancelsSend(hostKey: hostKey, clientKey: clientKey)
    }

    @Test("Cold-launch power intent awaits StoreKit verification for Personal second Host and Cloudflare route")
    func coldLaunchPowerIntentAwaitsStoreKitVerification() async throws {
        let clientKey = NoisePrivateKey()
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let firstHost = PairedHostRecord(
            hostName: "First Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.10:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let secondHost = PairedHostRecord(
            hostName: "Second Cloudflare Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["cf://second.example.com"],
            pairedAtUnixSeconds: 1_799_000_100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)

        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: billing
            ),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        #expect(store.entitlementSnapshot.tier == .free)
        let dualWSSCalls = Mutex(0)
        store.shortPowerDualWSSSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            dualWSSCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let secondHostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: secondHost.publicKeyHex)
        let result = await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: secondHostID, action: .lock, source: .appIntent)
        )
        #expect(
            result == .succeeded(
                HostPowerUpdate(hostID: secondHostID, hostName: "Second Cloudflare Host", powerState: .locked)
            )
        )
        #expect(dualWSSCalls.withLock { $0 } == 1)
        #expect(store.entitlementSnapshot.tier == .personalLifetime)
    }

    @Test("Background power intent uses bounded Tailscale node lifetime and restores stopped policy")
    func backgroundPowerIntentUsesBoundedTailnetLifetime() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let (store, hostID) = try await makeBackgroundTailnetPowerStore(
            hostKey: hostKey,
            clientKey: clientKey,
            driver: driver
        )
        await store.loadPairedHosts()
        await store.handleScenePhaseChange(.background)
        #expect(store.tailnetNodeState == .stopped)
        #expect(await driver.openNodeSockets == 0)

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

        await store.setRemoteAccessOn(false)
        let startsBeforeOff = await driver.calls.count { $0 == .start }
        let offOutcome = await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .sleep, source: .appIntent)
        )
        #expect(offOutcome == .failed(.unreachable))
        #expect(await driver.calls.count { $0 == .start } == startsBeforeOff)
    }

    @Test("Late power reply serializes snapshot updates and never restores a removed Host")
    func latePowerReplySerializesSnapshotUpdatesAndNeverRestoresRemovedHost() async throws {
        let now = Mutex<Int64>(1_800_000_000)
        let setup = try await makeTwoHostSerializationFixture(clock: { now.withLock { $0 } })
        let (enteredPowerA, enteredPowerACont) = AsyncStream<Void>.makeStream()
        let (resumePowerA, resumePowerACont) = AsyncStream<Void>.makeStream()
        setup.store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            if host == "192.168.1.10" {
                enteredPowerACont.yield()
                for await _ in resumePowerA {
                    break
                }
            }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let powerATask = Task { @MainActor in
            await setup.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: setup.hostAID, action: .lock, source: .appIntent)
            )
        }
        for await _ in enteredPowerA {
            break
        }

        let (enteredBarrier, enteredBarrierCont) = AsyncStream<Void>.makeStream()
        let (resumeBarrier, resumeBarrierCont) = AsyncStream<Void>.makeStream()
        let barrierTask = Task { @MainActor in
            await setup.store.enqueueHostKeychainOperation { () async in
                try? await setup.hostStore.removeHost(publicKeyHex: setup.hostAPublicKeyHex)
                enteredBarrierCont.yield()
                for await _ in resumeBarrier {
                    break
                }
            }
        }
        for await _ in enteredBarrier {
            break
        }

        now.withLock { $0 = 1_800_000_020 }
        resumePowerACont.yield()
        try? await Task.sleep(for: .milliseconds(50))
        let wroteOutsideQueue = (try? setup.snapshotStore.load().host(withID: setup.hostAID)?.powerState) == .locked
        resumeBarrierCont.yield()
        await barrierTask.value
        _ = await powerATask.value

        #expect(wroteOutsideQueue == false)
        let finalPayload = try setup.snapshotStore.load()
        #expect(finalPayload.host(withID: setup.hostAID) == nil)
        #expect(finalPayload.host(withID: setup.hostBID) != nil)
    }

    @Test("Metadata sync preserves Locked state and timestamp while a Session stays connected")
    func metadataSyncPreservesLockedStateAndTimestampWhileConnected() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let now = Mutex<Int64>(1_800_000_000)
        let fixture = try await makeStoreFixture(
            hostName: "Studio Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.30:51000"],
            clock: { now.withLock { $0 } }
        )
        defer { fixture.tearDown() }

        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 720, scaleFactor: 2)
        fixture.store.activeConnectedHostPublicKeyHex = hostKey.publicKey.hexString
        fixture.store.connectionState = .connected(
            hostName: "Studio Host",
            displays: [display],
            hostInputEnabled: true
        )

        now.withLock { $0 = 1_800_000_010 }
        await fixture.store.updateWidgetHostPowerStateSerialized(
            hostID: fixture.hostID,
            powerState: .locked,
            nowUnixSeconds: 1_800_000_010
        )

        now.withLock { $0 = 1_800_000_500 }
        _ = await fixture.store.createDeviceGroup(named: "Work")

        let afterGroupEdit = try #require(try fixture.snapshotStore.load().host(withID: fixture.hostID))
        #expect(afterGroupEdit.powerState == .locked)
        #expect(afterGroupEdit.powerStateUpdatedAtUnixSeconds == 1_800_000_010)
        #expect(afterGroupEdit.isPowerStateStale(atUnixSeconds: 1_800_000_500))
    }
}

private extension VetroPowerIntentsTests {
    func assertAppLockCancelsMidFlightSend(hostKey: NoisePrivateKey, clientKey: NoisePrivateKey) async throws {
        let fixture = try await makeStoreFixture(
            hostName: "Studio Mac",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.25:51000"],
            enableFaceIDLock: false,
            authPort: PowerAlwaysAvailableBiometricPort()
        )
        defer { fixture.tearDown() }
        #expect(fixture.store.faceIDLockController.enableLock())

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

        let sendTask = Task { @MainActor in
            await fixture.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: fixture.hostID, action: .lock, source: .appIntent)
            )
        }
        for await _ in enteredSend {
            break
        }
        _ = fixture.store.applyScenePhaseChangeSynchronously(.inactive)
        #expect(fixture.store.faceIDLockController.isLocked)
        resumeSendCont.yield()
        let outcome = await sendTask.value

        #expect(outcome == .failed(.appLocked))
        #expect(transmittedFrame.withLock { $0 } == false)
    }

    func assertProtectedDataUnavailableCancelsMidFlightSend(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey
    ) async throws {
        let protectedAvailable = Mutex(true)
        let fixture = try await makeStoreFixture(
            hostName: "Desk Mac",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.26:51000"],
            enableFaceIDLock: false
        )
        defer { fixture.tearDown() }
        fixture.store.isProtectedDataAvailable = { protectedAvailable.withLock { $0 } }

        let (entered, enteredCont) = AsyncStream<Void>.makeStream()
        let (resume, resumeCont) = AsyncStream<Void>.makeStream()
        let transmitted = Mutex(false)
        fixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            enteredCont.yield()
            for await _ in resume {
                break
            }
            guard !Task.isCancelled, await request.canSendPowerFrame() else {
                throw .powerActionCancelledByCaller
            }
            transmitted.withLock { $0 = true }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let task = Task { @MainActor in
            await fixture.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: fixture.hostID, action: .sleep, source: .appIntent)
            )
        }
        for await _ in entered {
            break
        }
        protectedAvailable.withLock { $0 = false }
        fixture.store.handleProtectedDataWillBecomeUnavailable()
        resumeCont.yield()
        let outcome = await task.value

        #expect(outcome == .failed(.keychainLocked))
        #expect(transmitted.withLock { $0 } == false)
    }

    func assertLockGenerationChangeCancelsSend(hostKey: NoisePrivateKey, clientKey: NoisePrivateKey) async {
        let generation = Mutex<UInt64>(1)
        let generationClient = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                generation.withLock { $0 = 2 }
                guard await request.canSendPowerFrame() else {
                    throw .powerActionCancelledByCaller
                }
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let record = PairedHostRecord(
            hostName: "Gen Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.27:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let coordinator = OSSurfacePowerCoordinator(
            authorizationState: {
                PowerAuthorizationState(
                    isAppLocked: false,
                    lockGeneration: generation.withLock { $0 },
                    isProtectedDataAvailable: true
                )
            },
            isPairing: { false },
            loadHosts: { [record] },
            loadIdentityKey: { clientKey },
            isHostFullControl: { _, _ in true },
            sendPowerAction: { action, hostRecord, _, hostPublicKey, _, canSendPowerFrame in
                await generationClient.sendPowerAction(
                    action,
                    routes: hostRecord.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: .personal,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            updatePowerStateSnapshot: { _, _, _ in },
            clock: { 1_800_000_000 },
            onHostMissing: {}
        )
        let outcome = await coordinator.runPowerIntent(
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex),
            action: .lock,
            source: .appIntent
        )
        #expect(outcome == .failed(.appLocked))
    }
}
