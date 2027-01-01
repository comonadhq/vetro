import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension OSSurfaceLaunchCoordinatorTests {
    @Test("Inactive initial scene holds launch across hydration and inactive dial rolls back without frames")
    func inactiveSceneHoldsHydrationAndBlocksActivationAndFrames() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Inactive Test Mac", keyByte: "7")
        try await PairedHostStore(backend: keychain).saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)

        let coldHarness = makeHarness(lockEnabled: false, initialSceneActive: false, keychain: keychain)
        _ = coldHarness.store.submitSurfaceLaunchNonBlocking(target: .host(hostID), source: .appIntent)
        await coldHarness.store.startDiscoveryAndLoad()
        #expect(coldHarness.dialedHostKeys.isEmpty)

        await coldHarness.store.handleScenePhaseChange(.active)
        await coldHarness.store.surfaceLaunchDrainTask?.value
        #expect(coldHarness.dialedHostKeys == [host.publicKeyHex])
        await coldHarness.store.disconnect(reason: "test cleanup")

        let dialHarness = makeHarness(lockEnabled: false, pauseDial: true, keychain: keychain)
        await dialHarness.store.startDiscoveryAndLoad()
        let dialTask = Task {
            await dialHarness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        }
        while dialHarness.lastTransport == nil {
            await Task.yield()
        }
        let transport = try #require(dialHarness.lastTransport)
        await transport.waitUntilDialStarted()

        await dialHarness.store.handleScenePhaseChange(.background)
        await transport.resumePausedDial()
        let outcome = await dialTask.value
        #expect(outcome == .cancelled)
        #expect(!dialHarness.store.connectionState.isConnected)

        let keyframe = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        let blockedBefore = dialHarness.store.faceIDLockController.blockedFrameCount
        dialHarness.store.renderVideoPacket(keyframe)
        #expect(dialHarness.store.faceIDLockController.blockedFrameCount == blockedBefore + 1)
        #expect(dialHarness.store.videoRenderer.renderedFrameCount == 0)
    }

    @Test("Superseding in-flight dial uses one drain and binds tokens per request (A -> B -> A)")
    func supersedingInFlightDialPreservesNewerRequestToken() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Host A", keyByte: "8")
        let hostB = makeHost(name: "Host B", keyByte: "9")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, pauseDial: true, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let taskA1 = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        }
        while harness.lastTransport == nil {
            await Task.yield()
        }
        let firstTransport = try #require(harness.lastTransport)
        await firstTransport.waitUntilDialStarted()

        let taskB = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idB)))
        }
        while harness.dialedHostKeys.count < 2 {
            await Task.yield()
        }
        let secondTransport = try #require(harness.lastTransport)
        await secondTransport.waitUntilDialStarted()

        let taskA2 = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        }
        while harness.dialedHostKeys.count < 3 {
            await Task.yield()
        }
        let thirdTransport = try #require(harness.lastTransport)
        await thirdTransport.waitUntilDialStarted()
        await thirdTransport.resumePausedDial()

        let outcomeA1 = await taskA1.value
        let outcomeB = await taskB.value
        let outcomeA2 = await taskA2.value
        #expect(outcomeA1 == .cancelled)
        #expect(outcomeB == .cancelled)
        #expect(outcomeA2 == .startedConnect(hostID: idA))
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex, hostB.publicKeyHex, hostA.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Removing a Host with long names still updates WidgetSnapshotStore within byte budget")
    func removeHostWithLongNamesUpdatesWidgetSnapshot() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let longPrefix = String(repeating: "LongMacName", count: 200)
        var allHosts: [PairedHostRecord] = []
        for idx in 0 ..< WidgetSnapshotPayload.maxHostCount {
            let record = PairedHostRecord(
                hostName: "\(longPrefix)-\(idx)",
                publicKeyHex: String(format: "%064x", idx + 1),
                endpoints: ["lan://192.168.1.10:47800"],
                pairedAtUnixSeconds: 1_796_000_000,
                lastConnectedAtUnixSeconds: nil
            )
            allHosts.append(record)
            try await hostStore.saveHost(record)
        }

        let harness = makeHarness(keychain: keychain)
        await harness.store.startDiscoveryAndLoad()
        let removedHost = try #require(allHosts.first)
        let removedID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: removedHost.publicKeyHex)
        #expect(try harness.store.widgetSnapshotStore.load().host(withID: removedID) != nil)

        await harness.store.removeHost(removedHost)
        let afterRemoval = try harness.store.widgetSnapshotStore.load()
        #expect(afterRemoval.host(withID: removedID) == nil)
        #expect(afterRemoval.hosts.count == WidgetSnapshotPayload.maxHostCount - 1)
    }

    @Test("Delayed welcome arriving after scene deactivation rolls back without activating Session")
    func delayedWelcomeWhileInactiveRollsBackInsteadOfActivating() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Welcome Race Mac", keyByte: "e")
        try await PairedHostStore(backend: keychain).saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let outcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        #expect(outcome == .startedConnect(hostID: hostID))
        let transport = try #require(harness.lastTransport)
        await transport.waitUntilReceiving()
        #expect(harness.store.activeConnectToken != nil)
        #expect(harness.store.inFlightSurfaceLaunchToken != nil)
        #expect(!harness.store.connectionState.isConnected)

        await harness.store.handleScenePhaseChange(.background)
        let welcomePayload = try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: host.hostName,
                displays: [DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)],
                inputEnabled: true,
                features: .v1Baseline
            )
        ).encode()
        let welcomeFrame = try WireFrame(channel: .control, payload: welcomePayload)
        await transport.deliverIncomingFrame(welcomeFrame)
        await harness.store.receiveLoopTask?.value

        #expect(!harness.store.connectionState.isConnected)
        #expect(harness.store.activeConnectToken == nil)
        #expect(harness.store.inFlightSurfaceLaunchToken == nil)

        await harness.store.handleScenePhaseChange(.active)
        let activeOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        #expect(activeOutcome == .startedConnect(hostID: hostID))
        let secondTransport = try #require(harness.lastTransport)
        await secondTransport.waitUntilReceiving()
        await secondTransport.deliverIncomingFrame(welcomeFrame)
        while !harness.store.connectionState.isConnected {
            await Task.yield()
        }
        #expect(harness.store.connectionState.isConnected)
        #expect(harness.store.activeConnectToken == nil)
        #expect(harness.store.inFlightSurfaceLaunchToken == nil)
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("A tap that ends a long interruption waits for the unlock [control:os-surface-after-interruption]")
    func launchAfterALongInterruptionWaits() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Studio Mac", keyByte: "e")
        try await PairedHostStore(backend: keychain).saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        let clock = InterruptionClock()
        let harness = makeHarness(lockEnabled: true, keychain: keychain, clock: clock)
        await harness.biometrics.configure(outcome: .authenticated, pause: false)
        await harness.store.startDiscoveryAndLoad()
        #expect(await harness.store.unlockWithFaceID())

        await harness.store.handleScenePhaseChange(.inactive)
        clock.pass(.seconds(61))
        _ = harness.store.submitSurfaceLaunchNonBlocking(target: .host(hostID), source: .appIntent)
        await harness.store.handleScenePhaseChange(.active)
        #expect(harness.store.faceIDLockController.isLocked)
        #expect(harness.store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
        #expect(harness.dialedHostKeys.isEmpty)

        #expect(await harness.store.unlockWithFaceID())
        await harness.store.surfaceLaunchDrainTask?.value
        #expect(harness.dialedHostKeys == [host.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("First inactive scene event on locked cold launch preserves queued intent until active unlock")
    func lockedColdLaunchSurvivesInitialInactiveObservation() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Cold Locked Mac", keyByte: "f")
        try await PairedHostStore(backend: keychain).saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)

        let defaultInactiveStore = WorkspaceStore(
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil,
            initialSceneActive: false
        )
        #expect(defaultInactiveStore.faceIDLockController.sceneState == .inactive)

        let harness = makeHarness(lockEnabled: true, initialSceneActive: false, keychain: keychain)
        #expect(harness.store.faceIDLockController.sceneState == .inactive)
        _ = harness.store.submitSurfaceLaunchNonBlocking(target: .host(hostID), source: .appIntent)
        #expect(harness.store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))

        await harness.store.handleScenePhaseChange(.inactive)
        #expect(harness.store.faceIDLockController.lockGeneration == 0)
        #expect(harness.store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
        #expect(harness.dialedHostKeys.isEmpty)

        await harness.store.startDiscoveryAndLoad()
        await harness.store.handleScenePhaseChange(.active)
        #expect(harness.store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
        #expect(harness.dialedHostKeys.isEmpty)

        await harness.biometrics.configure(outcome: .authenticated, pause: false)
        #expect(await harness.store.unlockWithFaceID())
        await harness.store.surfaceLaunchDrainTask?.value
        #expect(harness.dialedHostKeys == [host.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Cancelled drain keeps slot until exit and executes queued replacement request")
    func cancelledDrainHandsOffReplacementRequestWithoutErasingSlot() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Drain Host A", keyByte: "1")
        let hostB = makeHost(name: "Drain Host B", keyByte: "2")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        var releaseBlocker: CheckedContinuation<Void, Never>?
        let blockerTask = Task { @MainActor in
            await harness.store.enqueueHostKeychainOperation { () async in
                await withCheckedContinuation { continuation in
                    releaseBlocker = continuation
                }
            }
        }
        while releaseBlocker == nil {
            await Task.yield()
        }

        let taskA = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        }
        while harness.store.surfaceLaunchCoordinator.inFlightRequest == nil {
            await Task.yield()
        }

        await harness.store.handleScenePhaseChange(.background)
        #expect(harness.store.surfaceLaunchDrainTask != nil)

        await harness.store.handleScenePhaseChange(.active)
        let taskB = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idB)))
        }
        while harness.store.surfaceLaunchCoordinator.pendingRequest?.target != .host(idB) {
            await Task.yield()
        }

        releaseBlocker?.resume()
        await blockerTask.value
        let outcomeA = await taskA.value
        let outcomeB = await taskB.value
        #expect(outcomeA == .cancelled)
        #expect(outcomeB == .startedConnect(hostID: idB))
        #expect(harness.dialedHostKeys == [hostB.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Stale Keychain success does not overwrite lobby hosts after deactivation")
    func staleKeychainSuccessPreservesLobby() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Lobby Host A", keyByte: "3")
        let hostB = makeHost(name: "Lobby Host B", keyByte: "4")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()
        #expect(harness.store.pairedHosts.map(\.publicKeyHex) == [hostA.publicKeyHex])

        var releaseBlocker: CheckedContinuation<Void, Never>?
        let blocker = Task { @MainActor in
            await harness.store.enqueueHostKeychainOperation { () async in
                await withCheckedContinuation { continuation in
                    releaseBlocker = continuation
                }
            }
        }
        while releaseBlocker == nil {
            await Task.yield()
        }

        let staleSuccessTask = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        }
        while harness.store.surfaceLaunchCoordinator.inFlightRequest == nil {
            await Task.yield()
        }

        try await hostStore.saveHost(hostB)
        await harness.store.handleScenePhaseChange(.background)
        releaseBlocker?.resume()
        await blocker.value
        #expect(await staleSuccessTask.value == .cancelled)
        #expect(harness.store.pairedHosts.map(\.publicKeyHex) == [hostA.publicKeyHex])
        #expect(harness.store.lastErrorMessage == nil)
    }

    @Test("Superseded Keychain failure records cancelled instead of keychainLocked")
    func supersededKeychainFailureRecordsCancelled() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Superseded Host A", keyByte: "5")
        let hostB = makeHost(name: "Superseded Host B", keyByte: "6")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        var releaseBlocker: CheckedContinuation<Void, Never>?
        let blocker = Task { @MainActor in
            await harness.store.enqueueHostKeychainOperation { () async in
                await withCheckedContinuation { continuation in
                    releaseBlocker = continuation
                }
            }
        }
        while releaseBlocker == nil {
            await Task.yield()
        }

        keychain.setNextReadError(.readFailed("Device Keychain is locked"))
        let supersededTask = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        }
        while harness.store.surfaceLaunchCoordinator.inFlightRequest == nil {
            await Task.yield()
        }

        let replacementTask = Task {
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idB)))
        }
        while harness.store.surfaceLaunchCoordinator.pendingRequest?.target != .host(idB) {
            await Task.yield()
        }
        releaseBlocker?.resume()
        await blocker.value

        #expect(await supersededTask.value == .cancelled)
        #expect(await replacementTask.value == .startedConnect(hostID: idB))
        #expect(keychain.readErrorHitCount == 1)
        #expect(harness.store.lastErrorMessage == nil)
        await harness.store.disconnect(reason: "test cleanup")

        let coordinator = OSSurfaceLaunchCoordinator(isHydrated: true, isSceneActive: true)
        _ = coordinator.queueSurfaceLaunch(target: .host(idA), source: .widgetURL, isPairing: false)
        let claimed = try #require(coordinator.claimNextReadyRequest())
        _ = coordinator.queueSurfaceLaunch(target: .host(idB), source: .widgetURL, isPairing: false)
        _ = coordinator.finishRequest(claimed.request, cancelEpoch: claimed.cancelEpoch, outcome: .keychainLocked)
        #expect(coordinator.outcome(for: claimed.request.sequence) == .cancelled)
        #expect(coordinator.lastOutcome == .cancelled)
    }
}
