import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension OSSurfaceLaunchCoordinatorTests {
    private func makeWelcomeFrame(hostName: String) throws -> WireFrame {
        let payload = try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: hostName,
                displays: [DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)],
                inputEnabled: true,
                features: .v1Baseline
            )
        ).encode()
        return try WireFrame(channel: .control, payload: payload)
    }

    @Test("Replaced launch awaiting welcome while inactive cannot activate when scene reactivates")
    func replacedLaunchWhileInactiveCannotActivateDuringReplacementKeychainRead() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Replaced Host A", keyByte: "a")
        let hostB = makeHost(name: "Replacement Host B", keyByte: "b")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        #expect(
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
                == .startedConnect(hostID: idA)
        )
        let transportA = try #require(harness.lastTransport)
        await transportA.waitUntilReceiving()

        await harness.store.handleScenePhaseChange(.background)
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

        let decisionB = harness.store.submitSurfaceLaunchNonBlocking(target: .host(idB), source: .widgetURL)
        if case .deferredUntilReady = decisionB {
            #expect(true)
        } else {
            Issue.record("Expected deferredUntilReady for B while inactive, got \(decisionB)")
        }

        await harness.store.handleScenePhaseChange(.active)
        while harness.store.surfaceLaunchCoordinator.inFlightRequest?.target != .host(idB) {
            await Task.yield()
        }

        try await transportA.deliverIncomingFrame(makeWelcomeFrame(hostName: hostA.hostName))
        await Task.yield()
        #expect(!harness.store.connectionState.isConnected)
        #expect(harness.store.activeConnectedHostPublicKeyHex != hostA.publicKeyHex)

        releaseBlocker?.resume()
        await blocker.value
        await harness.store.surfaceLaunchDrainTask?.value
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex, hostB.publicKeyHex])

        let transportB = try #require(harness.lastTransport)
        await transportB.waitUntilReceiving()
        try await transportB.deliverIncomingFrame(makeWelcomeFrame(hostName: hostB.hostName))
        while !harness.store.connectionState.isConnected {
            await Task.yield()
        }
        #expect(harness.store.activeConnectedHostPublicKeyHex == hostB.publicKeyHex)
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Repeat launch for the same Mac while awaiting welcome deduplicates without restarting dial")
    func repeatLaunchWhileAwaitingWelcomeDeduplicatesWithoutRestart() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Dedup Welcome Mac", keyByte: "c")
        try await PairedHostStore(backend: keychain).saveHost(hostA)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let firstOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        #expect(firstOutcome == .startedConnect(hostID: idA))
        let transportA = try #require(harness.lastTransport)
        await transportA.waitUntilReceiving()
        let initialToken = try #require(harness.store.activeConnectToken)
        #expect(harness.store.surfaceLaunchCoordinator.awaitingWelcomeRequest?.target == .host(idA))

        let repeatOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        #expect(repeatOutcome == .startedConnect(hostID: idA))
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex])
        #expect(harness.store.activeConnectToken == initialToken)

        try await transportA.deliverIncomingFrame(makeWelcomeFrame(hostName: hostA.hostName))
        while !harness.store.connectionState.isConnected {
            await Task.yield()
        }
        #expect(harness.store.connectionState.isConnected)
        #expect(harness.store.surfaceLaunchCoordinator.awaitingWelcomeRequest == nil)
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Corrupt Device Groups Keychain data neither blocks direct Mac launch nor reports locked Keychain")
    func corruptDeviceGroupsDoesNotBlockDirectHostLaunchOrClaimLockedKeychain() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Direct Mac", keyByte: "d")
        try await PairedHostStore(backend: keychain).saveHost(hostA)
        try keychain.writeData(
            Data("{corrupt-group-json".utf8),
            service: DeviceGroupStore.defaultService,
            account: DeviceGroupStore.defaultAccount
        )
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let hostOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        #expect(hostOutcome == .startedConnect(hostID: idA))
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")

        let groupOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .group(UUID())))
        if case .connectFailed = groupOutcome {
            #expect(true)
        } else {
            Issue.record("Expected connectFailed for corrupt Device Groups JSON, got \(groupOutcome)")
        }
        #expect(groupOutcome != .keychainLocked)
        #expect(harness.store.lastErrorMessage != nil)
    }

    @Test("Duplicate Device Group IDs including mixed-case UUIDs fail group decode cleanly")
    func duplicateDeviceGroupIDsDoNotCrashStartupOrBlockDirectHostLaunch() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Startup Mac", keyByte: "e")
        try await PairedHostStore(backend: keychain).saveHost(hostA)
        let lowerID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let upperID = lowerID.uppercased()
        let groupUUID = try #require(UUID(uuidString: lowerID))
        let duplicateGroups = [
            DeviceGroup(id: lowerID, name: "Work", createdAtUnixSeconds: 100),
            DeviceGroup(id: upperID, name: "Home", createdAtUnixSeconds: 101)
        ]
        try keychain.writeData(
            JSONEncoder().encode(duplicateGroups),
            service: DeviceGroupStore.defaultService,
            account: DeviceGroupStore.defaultAccount
        )
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)

        await #expect(throws: ClientKeychainError.decodingFailed("Duplicate device group identifier")) {
            _ = try await DeviceGroupStore(backend: keychain).loadGroups()
        }

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        let staleHost = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Stale Mac",
            groupID: nil,
            groupName: nil,
            powerState: .unknown,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: 1
        )
        try harness.store.widgetSnapshotStore.syncWidgetSnapshots(hosts: [staleHost], groups: [], nowUnixSeconds: 1)

        await harness.store.startDiscoveryAndLoad()
        let synced = try harness.store.widgetSnapshotStore.load()
        #expect(synced.hosts.map(\.id) == [idA])
        #expect(synced.groups.isEmpty)

        let groupOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .group(groupUUID)))
        if case .connectFailed = groupOutcome {
            #expect(true)
        } else {
            Issue.record("Expected connectFailed for mixed-case duplicate groups, got \(groupOutcome)")
        }
        #expect(harness.dialedHostKeys.isEmpty)

        let outcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        #expect(outcome == .startedConnect(hostID: idA))
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Superseded awaiting-welcome receive failure does not publish Connection lost during replacement")
    func supersededAwaitingWelcomeReceiveFailureDoesNotPublishConnectionLost() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Drop Race A", keyByte: "7")
        let hostB = makeHost(name: "Drop Race B", keyByte: "8")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: false, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        #expect(
            await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
                == .startedConnect(hostID: idA)
        )
        let transportA = try #require(harness.lastTransport)
        await transportA.waitUntilReceiving()
        let sessionTokenA = harness.store.activeSessionToken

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

        _ = harness.store.submitSurfaceLaunchNonBlocking(target: .host(idB), source: .widgetURL)
        #expect(harness.store.activeConnectToken == nil)
        #expect(harness.store.activeSessionToken != sessionTokenA)

        await transportA.deliverReceiveError(.connectionClosed)
        await Task.yield()
        #expect(harness.store.lastErrorMessage == nil)
        #expect(harness.store.failoverStatus == .idle)

        releaseBlocker?.resume()
        await blocker.value
        await harness.store.surfaceLaunchDrainTask?.value
        #expect(harness.dialedHostKeys == [hostA.publicKeyHex, hostB.publicKeyHex])
        #expect(harness.store.lastErrorMessage == nil)
        await harness.store.disconnect(reason: "test cleanup")
    }
}
