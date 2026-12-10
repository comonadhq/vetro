import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Mac Details")
struct MacDetailsTests {
    @Test("Details model lists each saved route of a paired Mac with its state word")
    func detailsShowsEachSavedRouteWithState() async throws {
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: [
                "lan://192.168.1.24:47800",
                "ts://studio-vetro.tail1a2b3.ts.net",
                "cf://mac.example.com"
            ],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let backend = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: backend)
        try await hostStore.saveHost(host)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: backend),
            groupStore: DeviceGroupStore(backend: backend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()

        let rows = MacDetailsModel.routeRows(for: host, in: store)

        #expect(rows.map(\.title) == ["Local Network", "Tailscale", "Cloudflare Tunnel"])
        #expect(rows.map(\.address) == [
            "192.168.1.24:47800",
            "studio-vetro.tail1a2b3.ts.net",
            "mac.example.com"
        ])
        #expect(rows[0].stateWord == "Saved")
        #expect(rows[1].stateWord == TailnetReachSummary(reach: store.tailnetReach(for: host), hostName: host.hostName)
            .word)
        #expect(rows[2].stateWord == "Vetro Personal")
    }

    @Test("Remove asks confirmation first and deletes only the confirmed Mac out of two")
    func removeAsksFirstAndRemovesOneOfTwoMacs() async throws {
        let first = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "1", count: 64),
            endpoints: ["lan://192.168.1.24:47800"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let second = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: String(repeating: "2", count: 64),
            endpoints: ["lan://192.168.1.31:47800"],
            pairedAtUnixSeconds: 1_796_558_500,
            lastConnectedAtUnixSeconds: nil
        )
        let backend = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: backend)
        try await hostStore.saveHost(first)
        try await hostStore.saveHost(second)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: backend),
            groupStore: DeviceGroupStore(backend: backend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        #expect(store.pairedHosts.count == 2)

        var flow = MacRemovalConfirmationState()
        flow.requestRemoval(of: first)
        #expect(flow.pendingHost == first)
        #expect(store.pairedHosts.count == 2)

        flow.cancel()
        #expect(flow.pendingHost == nil)
        #expect(store.pairedHosts.count == 2)

        flow.requestRemoval(of: first)
        let pending = flow.takePendingHost()
        let confirmed = try #require(pending)
        #expect(confirmed == first)
        let secondTake = flow.takePendingHost()
        #expect(secondTake == nil)
        await store.removeHost(confirmed)
        #expect(flow.pendingHost == nil)
        #expect(store.pairedHosts.map(\.hostName) == ["MacBook Pro"])
    }

    @Test("Mac device kind infers laptop, mini, studio, and desktop glyphs from host names")
    func deviceKindInfersFromHostName() {
        #expect(MacDeviceKind.inferred(from: "Alex's MacBook Pro") == .laptop)
        #expect(MacDeviceKind.inferred(from: "Desk Mac mini") == .mini)
        #expect(MacDeviceKind.inferred(from: "Studio Mac") == .studio)
        #expect(MacDeviceKind.inferred(from: "Office iMac") == .desktop)
    }

    @Test("Lobby chunks attach a reach card under each Mac needing tailnet recovery and keep ready Macs in one card")
    func lobbyChunksAttachReachCardBeneathAffectedMac() {
        let studio = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "1", count: 64),
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let book = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: String(repeating: "2", count: 64),
            endpoints: ["lan://192.168.1.31:47800"],
            pairedAtUnixSeconds: 1_796_558_500,
            lastConnectedAtUnixSeconds: nil
        )

        let readyChunks = LobbyMacChunk.build(hosts: [studio, book]) { host in
            host == studio ? .ready : .lanOnly
        }
        #expect(readyChunks.count == 1)
        #expect(readyChunks[0].hosts == [studio, book])
        #expect(readyChunks[0].reachCardHost == nil)

        let recoveryChunks = LobbyMacChunk.build(hosts: [studio, book]) { host in
            host == studio ? .signIn : .lanOnly
        }
        #expect(recoveryChunks.count == 2)
        #expect(recoveryChunks[0].hosts == [studio])
        #expect(recoveryChunks[0].reachCardHost == studio)
        #expect(recoveryChunks[0].reachCardState == .signIn)
        #expect(recoveryChunks[1].hosts == [book])
        #expect(recoveryChunks[1].reachCardHost == nil)
    }

    @Test("Root connect action surfaces routeNeedsPersonal as an upgrade prompt")
    func rootConnectActionSurfacesUpgradePromptForTierRestrictedHost() async throws {
        let host = PairedHostRecord(
            hostName: "Cloudflare Mac",
            publicKeyHex: String(repeating: "c", count: 64),
            endpoints: ["cf://mac.example.com"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let backend = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: backend)
        try await hostStore.saveHost(host)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: backend),
            groupStore: DeviceGroupStore(backend: backend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()

        try? await store.connect(to: host)

        #expect(store.upgradePromptReason == .cloudflareTunnel)
    }

    @Test("Connecting preserves the protocol-version mismatch update instruction")
    func connectPreservesProtocolVersionMismatchMessage() async throws {
        let hostKey = NoisePrivateKey()
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.24:47800"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let backend = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: backend)
        try await hostStore.saveHost(host)
        let transport = ScriptedFailoverTransport(
            behaviorByTarget: [
                "192.168.1.24:47800": .fail(.protocolViolation(.unsupportedProtocolVersion(1)))
            ]
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: backend),
            groupStore: DeviceGroupStore(backend: backend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()

        try? await store.connect(to: host)

        #expect(store.lastErrorMessage == store.unsupportedProtocolVersionMessage(1))
    }

    @Test("Connecting surfaces pre-handshake Keychain failures to the lobby")
    func connectSurfacesPreHandshakeKeychainFailure() async throws {
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.24:47800"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let hostBackend = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: hostBackend)
        try await hostStore.saveHost(host)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: FailingIdentityKeychainBackend()),
            groupStore: DeviceGroupStore(backend: hostBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()

        try? await store.connect(to: host)

        #expect(store.lastErrorMessage.map { String(localized: $0).contains("Keychain locked") } == true)
        if case let .failed(message) = store.connectionState {
            #expect(String(localized: message).contains("Keychain locked"))
        } else {
            Issue.record("Expected failed connectionState, got \(store.connectionState)")
        }
    }

    @Test("Device group selection routes tier denials through onOpenUpgrade and assigns when entitled")
    func groupSelectionRoutesDenialsThroughCallback() async throws {
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.24:47800"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )
        let freeBackend = InMemoryClientKeychainBackend()
        let freeHostStore = PairedHostStore(backend: freeBackend)
        try await freeHostStore.saveHost(host)
        let freeStore = WorkspaceStore(
            hostStore: freeHostStore,
            identityStore: ClientIdentityStore(backend: freeBackend),
            groupStore: DeviceGroupStore(backend: freeBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        freeStore.deviceGroups = [DeviceGroup(id: "work", name: "Work", createdAtUnixSeconds: 1_796_558_400)]
        await freeStore.loadPairedHosts()

        var promptedReason: UpgradePromptReason?
        let deniedTask = MacDetailsModel.handleGroupSelection("work", for: host, in: freeStore) { reason in
            promptedReason = reason
        }
        #expect(deniedTask == nil)
        #expect(promptedReason == .deviceGroups)
        #expect(freeStore.upgradePromptReason == nil)

        let entitledBackend = InMemoryClientKeychainBackend()
        let entitledHostStore = PairedHostStore(backend: entitledBackend)
        try await entitledHostStore.saveHost(host)
        let entitledStore = WorkspaceStore(
            hostStore: entitledHostStore,
            identityStore: ClientIdentityStore(backend: entitledBackend),
            groupStore: DeviceGroupStore(backend: entitledBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        entitledStore.deviceGroups = [DeviceGroup(id: "work", name: "Work", createdAtUnixSeconds: 1_796_558_400)]
        await entitledStore.loadPairedHosts()

        var entitledUpgradeCalled = false
        let assignedTask = try #require(
            MacDetailsModel.handleGroupSelection("work", for: host, in: entitledStore) { _ in
                entitledUpgradeCalled = true
            }
        )
        await assignedTask.value
        #expect(entitledUpgradeCalled == false)
        #expect(entitledStore.pairedHosts.first?.groupID == "work")
    }
}

private struct FailingIdentityKeychainBackend: ClientKeychainBackend {
    func readData(service _: String, account _: String) throws(ClientKeychainError) -> Data? {
        throw .readFailed("Keychain locked")
    }

    func writeData(_: Data, service _: String, account _: String) throws(ClientKeychainError) {
        throw .writeFailed("Keychain locked")
    }

    func deleteData(service _: String, account _: String) throws(ClientKeychainError) {
        throw .deleteFailed("Keychain locked")
    }
}
