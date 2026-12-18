import AppIntents
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("OS Surface Power Intents and Widget Staleness")
struct VetroPowerIntentsTests {
    @Test(
        "Power intents run over short Noise with 0 frames [control:os-surface-power-intents]"
    )
    func powerIntentsRequireAuthAndRunShortNoiseWithoutSession() async throws {
        #expect(LockHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(SleepHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(WakeHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(RunHostPowerControlIntent.authenticationPolicy == .requiresAuthentication)
        #expect(LockHostIntent.supportedModes == .background)
        #expect(SleepHostIntent.supportedModes == .background)
        #expect(WakeHostIntent.supportedModes == .background)

        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        let receivedActions = Mutex<[PowerActionKind]>([])
        await arbiter.setPowerActionHandler { request in
            receivedActions.withLock { $0.append(request.action) }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let now = Mutex<Int64>(1_800_000_000)
        let reloadCount = Mutex(0)
        let fixture = try await makeStoreFixture(
            hostName: "Studio Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://127.0.0.1:\(port)"],
            clock: { now.withLock { $0 } },
            onReload: { reloadCount.withLock { $0 += 1 } }
        )
        defer { fixture.tearDown() }

        let entity = WidgetHostEntity(id: fixture.hostID, displayName: "Studio Host")
        _ = try await LockHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock])
        #expect(fixture.store.connectionState == .disconnected)
        #expect(await arbiter.activeSessionID == nil)
        let lockedSnap = try #require(try fixture.snapshotStore.load().host(withID: fixture.hostID))
        #expect(lockedSnap.powerState == .locked)
        #expect(lockedSnap.powerStateUpdatedAtUnixSeconds == 1_800_000_000)

        now.withLock { $0 = 1_800_000_050 }
        _ = try await SleepHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock, .sleep])
        #expect(fixture.store.connectionState == .disconnected)
        let asleepSnap = try #require(try fixture.snapshotStore.load().host(withID: fixture.hostID))
        #expect(asleepSnap.powerState == .asleep)
        #expect(asleepSnap.powerStateUpdatedAtUnixSeconds == 1_800_000_050)
        #expect(reloadCount.withLock { $0 } >= 2)

        _ = try await WakeHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock, .sleep])
        try await Self.assertLeftIdentityAndAssociativityLaws()
    }

    @Test(
        "Face ID lock, locked Keychain, and view-only pairing run 0 Host power calls"
    )
    func lockedAppLockedKeychainAndViewOnlyRunZeroHostCalls() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let networkCalls = Mutex(0)

        let lockedFixture = try await makeStoreFixture(
            hostName: "Locked Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.20:51000"],
            enableFaceIDLock: true
        )
        lockedFixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let lockedRes = await lockedFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: lockedFixture.hostID, action: .lock, source: .appIntent)
        )
        #expect(lockedRes == .failed(.appLocked))
        #expect(networkCalls.withLock { $0 } == 0)

        let controlRes = await lockedFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: lockedFixture.hostID, action: .sleep, source: .controlCenter)
        )
        #expect(controlRes == .deferred)
        #expect(lockedFixture.store.pendingControlCenterPowerRequest?.hostID == lockedFixture.hostID)
        #expect(networkCalls.withLock { $0 } == 0)
        lockedFixture.store.reconcileSurfaceLaunchLifecycle(didEnterBackground: true)
        #expect(lockedFixture.store.pendingControlCenterPowerRequest == nil)
        lockedFixture.tearDown()

        let lockedKeychainBackend = LockedReadClientKeychainBackend()
        let keychainStore = WorkspaceStore(
            hostStore: PairedHostStore(backend: lockedKeychainBackend),
            identityStore: ClientIdentityStore(backend: lockedKeychainBackend),
            groupStore: DeviceGroupStore(backend: lockedKeychainBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        keychainStore.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let kcOutcome = await keychainStore.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: UUID(), action: .lock, source: .appIntent)
        )
        #expect(kcOutcome == .failed(.keychainLocked))
        #expect(networkCalls.withLock { $0 } == 0)

        let extraHostFixture = try await makeFreeTierTwoHostFixture(clientStaticKey: clientKey)
        extraHostFixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let viewOnlyOutcome = await extraHostFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: extraHostFixture.extraHostID, action: .lock, source: .appIntent)
        )
        #expect(viewOnlyOutcome == .failed(.viewOnlyPairing))
        #expect(networkCalls.withLock { $0 } == 0)
        extraHostFixture.tearDown()
    }

    @Test(
        "Widget power state marks stale at 5m and preserves prior snapshot [control:widget-power-staleness]"
    )
    func widgetPowerStateStalenessTimelineAndAtomicFallback() async throws {
        let secretKeyHex = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: secretKeyHex)
        let recordedAt: Int64 = 1_800_000_000
        let initialHost = WidgetHostSnapshot(
            id: hostID,
            displayName: "Boardroom Studio",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: recordedAt,
            updatedAtUnixSeconds: recordedAt,
            powerStateUpdatedAtUnixSeconds: recordedAt
        )
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        try store.syncWidgetSnapshots(hosts: [initialHost], groups: [], nowUnixSeconds: recordedAt)

        backend.setNextWriteError(.writeFailed("Simulated disk error"))
        #expect(throws: WidgetSnapshotError.writeFailed("Simulated disk error")) {
            try store.updatePowerStateSnapshot(
                hostID: hostID,
                powerState: .locked,
                nowUnixSeconds: recordedAt + 20
            )
        }
        let preserved = try #require(try store.load().host(withID: hostID))
        #expect(preserved.powerState == .awake)
        #expect(preserved.powerStateUpdatedAtUnixSeconds == recordedAt)

        try store.updatePowerStateSnapshot(hostID: hostID, powerState: .locked, nowUnixSeconds: recordedAt + 20)
        let rawJSON = try #require(
            backend.rawData(forKey: WidgetSnapshotStore.storageKey).flatMap { String(data: $0, encoding: .utf8) }
        )
        #expect(!rawJSON.lowercased().contains(secretKeyHex))
        #expect(!rawJSON.contains("publicKey"))

        let updated = try #require(try store.load().host(withID: hostID))
        #expect(updated.powerState == .locked)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 299) == false)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 300) == true)

        let freshDate = Date(timeIntervalSince1970: TimeInterval(recordedAt + 120))
        let specs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: freshDate
        )
        #expect(specs.count == 2)
        #expect(specs[0].date == freshDate)
        #expect(specs[1].date == Date(timeIntervalSince1970: TimeInterval(recordedAt + 20 + 300)))
        #expect(WidgetPowerStatusCopy.homeScreenBadge(for: updated, at: specs[0].date) == "Locked")
        #expect(WidgetPowerStatusCopy.homeScreenBadge(for: updated, at: specs[1].date) == "Locked · Stale")

        let alreadyStaleDate = Date(timeIntervalSince1970: TimeInterval(recordedAt + 600))
        let staleSpecs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: alreadyStaleDate
        )
        #expect(staleSpecs.count == 1)

        #expect(WidgetPrivacyCopy.lockScreenText(for: updated) == "Vetro")
        #expect(WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: updated) == "Vetro")
        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .lock) == "Lock Host")
        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .sleep) == "Sleep Host")
        try await Self.assertRightIdentityLaws()
    }

    @Test("Coordinator composes sendPowerAction and snapshot update")
    func coordinatorComposesSendPowerActionAndSnapshotUpdate() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.40:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        try snapshotStore.syncWidgetSnapshots(
            hosts: [
                WidgetHostSnapshot(
                    id: hostID,
                    displayName: record.hostName,
                    groupID: nil,
                    groupName: nil,
                    powerState: .awake,
                    lastConnectedAtUnixSeconds: nil,
                    updatedAtUnixSeconds: 1_800_000_000,
                    powerStateUpdatedAtUnixSeconds: 1_800_000_000
                )
            ],
            groups: [],
            nowUnixSeconds: 1_800_000_000
        )

        let refusingClient = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedViewOnly)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let coordinator = OSSurfacePowerCoordinator(
            authorizationState: {
                PowerAuthorizationState(isAppLocked: false, lockGeneration: 0, isProtectedDataAvailable: true)
            },
            isPairing: { false },
            loadHosts: { [record] },
            loadIdentityKey: { clientKey },
            isHostFullControl: { _, _ in true },
            sendPowerAction: { action, hostRecord, _, hostPublicKey, _, canSendPowerFrame in
                await refusingClient.sendPowerAction(
                    action,
                    routes: hostRecord.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: .personal,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            updatePowerStateSnapshot: { updatedHostID, powerState, nowUnixSeconds in
                try? snapshotStore.updatePowerStateSnapshot(
                    hostID: updatedHostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds
                )
            },
            clock: { 1_800_000_100 },
            onHostMissing: {}
        )
        let refused = await coordinator.runPowerIntent(hostID: hostID, action: .lock, source: .appIntent)
        #expect(refused == .failed(.hostViewOnly))
        #expect(try snapshotStore.load().host(withID: hostID)?.powerState == .awake)
    }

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

        #expect(smallSection.contains("powerActionButtons(for: host)"))
        #expect(smallSection.contains(".widgetURL(primaryLaunchURL)"))
        #expect(mediumSection.contains("powerActionButtons(for: selected)"))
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
        let fixture = try await makeStoreFixture(
            hostName: "Studio Mac",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.25:51000"],
            enableFaceIDLock: false,
            authPort: AlwaysAvailableBiometricPort()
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

        let protectedAvailable = Mutex(true)
        let protectedFixture = try await makeStoreFixture(
            hostName: "Desk Mac",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.26:51000"],
            enableFaceIDLock: false
        )
        defer { protectedFixture.tearDown() }
        protectedFixture.store.isProtectedDataAvailable = { protectedAvailable.withLock { $0 } }

        let (enteredProtected, enteredProtectedCont) = AsyncStream<Void>.makeStream()
        let (resumeProtected, resumeProtectedCont) = AsyncStream<Void>.makeStream()
        let protectedTransmitted = Mutex(false)
        protectedFixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            enteredProtectedCont.yield()
            for await _ in resumeProtected {
                break
            }
            guard !Task.isCancelled, await request.canSendPowerFrame() else {
                throw .powerActionCancelledByCaller
            }
            protectedTransmitted.withLock { $0 = true }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let protectedTask = Task { @MainActor in
            await protectedFixture.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: protectedFixture.hostID, action: .sleep, source: .appIntent)
            )
        }
        for await _ in enteredProtected {
            break
        }
        protectedAvailable.withLock { $0 = false }
        protectedFixture.store.handleProtectedDataWillBecomeUnavailable()
        resumeProtectedCont.yield()
        let protectedOutcome = await protectedTask.value

        #expect(protectedOutcome == .failed(.keychainLocked))
        #expect(protectedTransmitted.withLock { $0 } == false)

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
        let genCoordinator = OSSurfacePowerCoordinator(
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
        let genOutcome = await genCoordinator.runPowerIntent(
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex),
            action: .lock,
            source: .appIntent
        )
        #expect(genOutcome == .failed(.appLocked))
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
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billing
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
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
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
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

        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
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
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostRecord.publicKeyHex)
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
        let clientKey = NoisePrivateKey()
        let hostAKey = NoisePrivateKey()
        let hostBKey = NoisePrivateKey()
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let hostA = PairedHostRecord(
            hostName: "Host A",
            publicKeyHex: hostAKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.10:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostB = PairedHostRecord(
            hostName: "Host B",
            publicKeyHex: hostBKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.11:51000"],
            pairedAtUnixSeconds: 1_799_000_100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)

        let hostAID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let hostBID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)
        let snapshotBackend = InMemoryWidgetSnapshotBackend()
        let snapshotStore = WidgetSnapshotStore(backend: snapshotBackend)
        let now = Mutex<Int64>(1_800_000_000)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: { now.withLock { $0 } },
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {}
        )
        await store.loadPairedHosts()
        await store.syncWidgetSnapshotsSerialized()

        let (enteredPowerA, enteredPowerACont) = AsyncStream<Void>.makeStream()
        let (resumePowerA, resumePowerACont) = AsyncStream<Void>.makeStream()
        store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            if host == "192.168.1.10" {
                enteredPowerACont.yield()
                for await _ in resumePowerA {
                    break
                }
            }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let powerATask = Task { @MainActor in
            await store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: hostAID, action: .lock, source: .appIntent)
            )
        }
        for await _ in enteredPowerA {
            break
        }

        let (enteredBarrier, enteredBarrierCont) = AsyncStream<Void>.makeStream()
        let (resumeBarrier, resumeBarrierCont) = AsyncStream<Void>.makeStream()
        let barrierTask = Task { @MainActor in
            await store.enqueueHostKeychainOperation { () async in
                try? await hostStore.removeHost(publicKeyHex: hostA.publicKeyHex)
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
        let wroteOutsideQueue = (try? snapshotStore.load().host(withID: hostAID)?.powerState) == .locked
        resumeBarrierCont.yield()
        await barrierTask.value
        _ = await powerATask.value

        #expect(wroteOutsideQueue == false)
        let finalPayload = try snapshotStore.load()
        #expect(finalPayload.host(withID: hostAID) == nil)
        #expect(finalPayload.host(withID: hostBID) != nil)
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

private struct PowerIntentFixture {
    let store: WorkspaceStore
    let snapshotStore: WidgetSnapshotStore
    let hostID: UUID

    @MainActor
    func tearDown() {
        store.unregisterForOSSurfaceLaunches()
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
    }
}

private struct FreeTierTwoHostFixture {
    let store: WorkspaceStore
    let extraHostID: UUID

    @MainActor
    func tearDown() {
        store.unregisterForOSSurfaceLaunches()
        OSSurfacePowerDispatch.clearBufferedRequest()
    }
}

private struct AlwaysAvailableBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private final class LockedReadClientKeychainBackend: ClientKeychainBackend, Sendable {
    func readData(service _: String, account _: String) throws(ClientKeychainError) -> Data? {
        throw .readFailed("errSecInteractionNotAllowed")
    }

    func writeData(_: Data, service _: String, account _: String) throws(ClientKeychainError) {
        throw .writeFailed("errSecInteractionNotAllowed")
    }

    func deleteData(service _: String, account _: String) throws(ClientKeychainError) {
        throw .deleteFailed("errSecInteractionNotAllowed")
    }
}

private extension VetroPowerIntentsTests {
    func makeStoreFixture(
        hostName: String,
        hostPublicKey: NoisePublicKey,
        clientStaticKey: NoisePrivateKey,
        endpoints: [String],
        enableFaceIDLock: Bool = false,
        authPort: any BiometricAuthPort = LocalAuthenticationBiometricPort(),
        clock: @escaping @Sendable () -> Int64 = { 1_800_000_000 },
        onReload: @escaping @Sendable () -> Void = {}
    ) async throws -> PowerIntentFixture {
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
        let keychain = InMemoryClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: keychain)
        try keychain.writeData(
            clientStaticKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: hostName,
            publicKeyHex: hostPublicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let prefs = InMemoryClientPreferenceBackend()
        if enableFaceIDLock {
            prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        }
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(authPort: authPort, preferences: prefs),
            enableBonjour: false,
            clock: clock,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: onReload
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        await store.syncWidgetSnapshotsSerialized()
        return PowerIntentFixture(
            store: store,
            snapshotStore: snapshotStore,
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostPublicKey.hexString)
        )
    }

    func makeFreeTierTwoHostFixture(clientStaticKey: NoisePrivateKey) async throws -> FreeTierTwoHostFixture {
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientStaticKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let primary = PairedHostRecord(
            hostName: "Primary Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.10:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let extra = PairedHostRecord(
            hostName: "Extra Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.11:51000"],
            pairedAtUnixSeconds: 1_799_000_100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(primary)
        try await hostStore.saveHost(extra)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        store.entitlementSnapshot = ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            tier: .free,
            hasPendingPurchase: false
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        return FreeTierTwoHostFixture(
            store: store,
            extraHostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: extra.publicKeyHex)
        )
    }
}
