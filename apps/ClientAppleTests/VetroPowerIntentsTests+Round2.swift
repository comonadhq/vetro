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

    @Test("Fallback power snapshot update shares one writer with WorkspaceStore Host removal")
    func fallbackPowerUpdateSharesWriterWithWorkspaceHostRemoval() async throws {
        let setup = try await makeFallbackSnapshotRaceFixture()
        let (enteredFallbackWrite, enteredFallbackWriteCont) = AsyncStream<Void>.makeStream()
        let (resumeFallbackWrite, resumeFallbackWriteCont) = AsyncStream<Void>.makeStream()
        setup.gatedBackend.armPauseBeforeNextWrite(
            onPaused: { enteredFallbackWriteCont.yield() },
            waitUntilResumed: {
                for await _ in resumeFallbackWrite {
                    break
                }
            }
        )
        let fallbackTask = Task {
            defer { enteredFallbackWriteCont.finish() }
            return await setup.fallbackCoordinator.runPowerIntent(
                hostID: setup.hostAID,
                action: .lock,
                source: .appIntent
            )
        }
        var enteredWrite = false
        for await _ in enteredFallbackWrite {
            enteredWrite = true
            break
        }
        #expect(enteredWrite)
        let removeTask = Task { @MainActor in
            await setup.store.removeHost(setup.hostA)
        }
        try? await Task.sleep(for: .milliseconds(50))
        resumeFallbackWriteCont.yield()
        let fallbackResult = await fallbackTask.value
        await removeTask.value

        #expect(
            fallbackResult == .succeeded(
                HostPowerUpdate(hostID: setup.hostAID, hostName: "Host A", powerState: .locked)
            )
        )
        let finalPayload = try setup.snapshotStore.load()
        #expect(finalPayload.host(withID: setup.hostAID) == nil)
        #expect(finalPayload.host(withID: setup.hostBID) != nil)
    }

    @Test("Home Screen widget power buttons require unambiguous target and label target on medium widget")
    func homeScreenWidgetPowerButtonsIdentifyTargetAndAvoidSilentRetargeting() throws {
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

        #expect(smallSection.contains("entry.powerTargetHost"))
        #expect(mediumSection.contains("entry.powerTargetHost"))
        #expect(mediumSection.contains("Text(powerTarget.displayName)"))
        #expect(!mediumSection.contains("if let selected = entry.primaryHost"))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let studio = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Studio Host",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 1_800_000_000,
            updatedAtUnixSeconds: 1_800_000_000
        )
        let alpha = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Alpha Host",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 1_800_000_000,
            updatedAtUnixSeconds: 1_800_000_000
        )
        let singlePayload = WidgetSnapshotPayload(hosts: [studio], groups: [], updatedAtUnixSeconds: 1_800_000_000)
        let singleSpecs = WidgetHostTimelineBuilder.makeEntries(payload: singlePayload, selectedID: nil, now: now)
        #expect(singleSpecs.first?.powerTargetHost == studio)

        let multiPayload = WidgetSnapshotPayload(
            hosts: [alpha, studio],
            groups: [],
            updatedAtUnixSeconds: 1_800_000_000
        )
        let unconfiguredMulti = WidgetHostTimelineBuilder.makeEntries(payload: multiPayload, selectedID: nil, now: now)
        #expect(unconfiguredMulti.first?.powerTargetHost == nil)

        let explicitMulti = WidgetHostTimelineBuilder.makeEntries(
            payload: multiPayload,
            selectedID: studio.id,
            now: now
        )
        #expect(explicitMulti.first?.powerTargetHost == studio)

        let missingSelected = WidgetHostTimelineBuilder.makeEntries(payload: multiPayload, selectedID: UUID(), now: now)
        #expect(missingSelected.first?.powerTargetHost == nil)
    }

    @Test("Deferred Control Center power over Tailscale awaits foreground policy and node readiness after unlock")
    func deferredControlCenterPowerOverTailscaleAwaitsForegroundReadinessAfterUnlock() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let starting = TailnetNodeStatus(
            backendState: .starting,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )
        let running = try signedInClientStatus()
        let driver = DelayedStartTailnetDriver(statuses: [starting, running], steadyStatus: running)
        let (store, hostID) = try await makeColdLockedTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeDelayedTailnet(driver: driver)
        )
        let dialedHost = Mutex<String?>(nil)
        store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            dialedHost.withLock { $0 = host }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let deferred = await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .lock, source: .controlCenter)
        )
        #expect(deferred == .deferred)

        _ = store.applyScenePhaseChangeSynchronously(.active)
        #expect(await store.unlockWithFaceID())
        await store.controlCenterPowerTask?.value

        #expect(dialedHost.withLock { $0 } == "127.0.0.1")
        #expect(store.lastErrorMessage == nil)
        store.unregisterForOSSurfaceLaunches()
    }

    @Test("Foreground power request bounds blocked first Tailnet status read to one deadline and cancellation")
    func foregroundPowerRequestBoundsBlockedFirstTailnetStatusRead() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let running = try signedInClientStatus()
        let driver = BlockedFirstStatusTailnetDriver(readyStatus: running)
        let (store, hostID) = try await makeColdLockedTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeBlockedStatusTailnet(driver: driver),
            surfaceRequestTimeout: .milliseconds(80)
        )
        let dialedHost = Mutex<String?>(nil)
        store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            dialedHost.withLock { $0 = host }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        _ = await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .lock, source: .controlCenter)
        )
        _ = store.applyScenePhaseChangeSynchronously(.active)
        #expect(await store.unlockWithFaceID())
        let startedAt = ContinuousClock.now
        await driver.waitUntilBlocked()
        await store.controlCenterPowerTask?.value
        #expect(ContinuousClock.now - startedAt < .seconds(2))
        #expect(await driver.completedFirstStatus == false)
        #expect(dialedHost.withLock { $0 } == nil)
        await driver.release()
        await store.tailnetPolicyTail?.value
        #expect(store.tailnetCommand == .run)
        #expect(await driver.completedFirstStatus)

        let cancelDriver = BlockedFirstStatusTailnetDriver(readyStatus: running)
        let (cancelStore, cancelHostID) = try await makeColdLockedTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeBlockedStatusTailnet(driver: cancelDriver),
            surfaceRequestTimeout: .seconds(3)
        )
        _ = cancelStore.applyScenePhaseChangeSynchronously(.active)
        #expect(await cancelStore.unlockWithFaceID())
        await cancelDriver.waitUntilBlocked()
        let callerTask = Task { @MainActor in
            await cancelStore.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: cancelHostID, action: .sleep, source: .appIntent)
            )
        }
        try? await Task.sleep(for: .milliseconds(35))
        let cancelledAt = ContinuousClock.now
        callerTask.cancel()
        _ = await callerTask.value
        #expect(ContinuousClock.now - cancelledAt < .seconds(2))
        #expect(await cancelDriver.completedFirstStatus == false)
        await cancelDriver.release()
        await cancelStore.tailnetPolicyTail?.value
        #expect(await cancelDriver.completedFirstStatus)
        store.unregisterForOSSurfaceLaunches()
        cancelStore.unregisterForOSSurfaceLaunches()
    }

    @Test("Fallback Tailnet lease bounds cleanup wait during blocked start and eventually shuts down")
    func fallbackTailnetLeaseBoundsCleanupOnCancelledBlockedStartAndEventuallyShutsDown() async throws {
        let running = try signedInClientStatus()
        let driver = BlockedFirstStatusTailnetDriver(readyStatus: running)
        let tailnet = makeBlockedStatusTailnet(driver: driver)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let lease = FallbackBackgroundTailnetLease(
            hostStore: hostStore,
            makeTailnet: { tailnet }
        )
        let route = try TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net")

        let dialTask = Task {
            let endpoint = await lease.dialEndpoint(for: route)
            await lease.end()
            return endpoint
        }
        await driver.waitUntilBlocked()
        let cancelledAt = ContinuousClock.now
        dialTask.cancel()
        let endpoint = await dialTask.value

        #expect(endpoint == nil)
        #expect(ContinuousClock.now - cancelledAt < .seconds(2))
        #expect(await driver.completedFirstStatus == false)
        await driver.release()
        await lease.awaitScheduledShutdown()
        #expect(await driver.completedFirstStatus)
        #expect(await driver.isStopped)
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
