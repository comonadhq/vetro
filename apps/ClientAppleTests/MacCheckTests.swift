import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

private let battery = MacBattery(percent: 82, isCharging: false)

@MainActor
@Suite("The first screen checks each Mac", .serialized)
struct MacCheckTests {
    @Test("A Mac with a fresh fact gets no check, and each other one gets one [control:mac-check-scope]")
    func onlyMacsWithNoFactGetACheck() async throws {
        let checks = CheckedAddresses(answering: [Self.address("c")])
        let time = Mutex<Int64>(10000)
        let (fresh, silent, answering) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"), Self.mac("C", key: "c"))
        let store = try await Self.makeStore(macs: [fresh, silent, answering], checks: checks) { time.withLock { $0 } }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: fresh.publicKeyHex, powerState: .locked)
        await store.checkMacs()
        #expect(await checks.all.sorted() == [Self.address("b"), Self.address("c")])
        #expect(store.macState(of: fresh) == .known(.locked, battery: nil))
        #expect(store.macState(of: silent) == .missed(.noAnswerHere))
        #expect(store.macState(of: answering) == .known(.awake, battery: nil))

        for wait in [30, 60, 120, 300, 300] as [Int64] {
            store.recordWidgetHostPowerState(forHostPublicKeyHex: fresh.publicKeyHex, powerState: .locked)
            store.recordWidgetHostPowerState(forHostPublicKeyHex: answering.publicKeyHex, powerState: .awake)
            let before = await checks.all.count
            time.withLock { $0 += wait - 1 }
            await store.checkMacs()
            #expect(await checks.all.count == before)
            time.withLock { $0 += 1 }
            store.recordWidgetHostPowerState(forHostPublicKeyHex: fresh.publicKeyHex, powerState: .locked)
            store.recordWidgetHostPowerState(forHostPublicKeyHex: answering.publicKeyHex, powerState: .awake)
            await store.checkMacs()
            #expect(await checks.all.dropFirst(before) == [Self.address("b")])
        }

        await store.removeHost(fresh)
        #expect(store.firstScreen.facts[fresh.publicKeyHex] == nil)
    }

    @Test("A saved state returns after a new start, and an old one does not [control:mac-state-restart]")
    func savedStateReturnsAfterANewStart() async throws {
        let time = Mutex<Int64>(10000)
        let (first, second) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"))
        let store = try await Self.makeStore(macs: [first, second], checks: CheckedAddresses()) { time.withLock { $0 } }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: first.publicKeyHex, powerState: .locked)
        let id = WidgetHostSnapshot.stableHostID(forPublicKeyHex: first.publicKeyHex)
        try await waitForClientCondition(label: "the saved state") {
            store.widgetSnapshotStore.loadRecovering().hosts.first { $0.id == id }?.powerState == .locked
        }
        store.firstScreen = FirstScreenRuntime()
        store.restoreMacFacts()
        #expect(store.macState(of: first) == .known(.locked, battery: nil))
        #expect(store.macState(of: second) == .checking)

        time.withLock { $0 += 300 }
        store.firstScreen = FirstScreenRuntime()
        store.restoreMacFacts()
        #expect(store.macState(of: first) == .checking)
    }

    @Test("A pull checks each Mac, and an answer keeps the lock and the battery [control:mac-check-pull]")
    func pullChecksEachMac() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let (locked, asleep, silent) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"), Self.mac("C", key: "c"))
        let store = try await Self.makeStore(macs: [locked, asleep, silent], checks: checks) { 10000 }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: locked.publicKeyHex, powerState: .locked)
        store.recordWidgetHostPowerState(forHostPublicKeyHex: asleep.publicKeyHex, powerState: .asleep)
        store.recordWidgetHostPowerState(forHostPublicKeyHex: silent.publicKeyHex, powerState: .awake)
        store.firstScreen.facts[locked.publicKeyHex]?.sample = BatterySample(battery: battery, atUnixSeconds: 9900)

        await store.checkMacsAgain()
        #expect(await checks.all.count == 3)
        #expect(store.macState(of: locked) == .known(.locked, battery: battery))
        #expect(store.macState(of: asleep) == .known(.asleep, battery: nil))
        #expect(store.macState(of: silent) == .missed(.noAnswerHere))
    }

    @Test("A Mac nearby answers at its new address, and a phone with no network asks nobody [control:mac-check-route]")
    func nearbyMacAnswersAtItsNewAddress() async throws {
        let checks = CheckedAddresses()
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
        let firstReason = store.macCheckReason
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        #expect(store.macCheckReason != firstReason)
        await store.checkMacs()
        #expect(store.macState(of: mac) == .missed(.noNetwork))
        #expect(await checks.all.isEmpty)
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        #expect(store.macState(of: mac) == .missed(.noNetwork))

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
        store.setDiscoveredHostsForTesting([Self.nearby(mac)])
        #expect(store.firstScreen.localAnswers.isEmpty)
        await store.checkMacsAgain()
        #expect(store.firstScreen.localAnswers == [mac.publicKeyHex: 10000])
        #expect(await checks.all == ["nearby A"])
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
    }

    @Test("A Tailscale answer of a device nearby proves nothing [control:mac-check-forged-tailscale]")
    func nearbyTailscaleAnswerProvesNothing() async throws {
        let checks = CheckedAddresses(nearbyAnswer: .tailscalePeerDenied("forged"))
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
        store.setDiscoveredHostsForTesting([Self.nearby(mac)])

        await store.checkMacsAgain()

        #expect(await checks.all.first == "nearby A")
        #expect(store.macState(of: mac) == .missed(.noAnswerHere))
    }

    @Test("A reconnection stops the checks, and its end starts them again [control:mac-check-reconnect]")
    func reconnectionStopsTheChecks() async throws {
        let checks = CheckedAddresses()
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
        let free = store.macCheckReason
        store.firstScreen.missedChecks[mac.publicKeyHex] = MissedMacChecks(
            count: 2,
            reason: .needsSignIn,
            atUnixSeconds: 10000
        )
        store.connectionState = .reconnecting(hostName: "A")
        #expect(store.macCheckReason != free)
        let follow = Task { await store.followMacs() }
        follow.cancel()
        await follow.value
        #expect(store.macState(of: mac) == .missed(.needsSignIn))
        await store.checkMacsAgain()
        #expect(await checks.all.isEmpty)
        store.connectionState = .disconnected
        #expect(store.macCheckReason == free)
        let nextFollow = Task { await store.followMacs() }
        try await waitForClientCondition(label: "the check") { await checks.all.count == 1 }
        nextFollow.cancel()
        await nextFollow.value
    }

    @Test("A busy or rejecting Mac is awake but has no confirmed route")
    func busyRoute() async throws {
        for reason in [NetworkAdapterError.hostBusy, .unauthorizedPeer] {
            let mac = Self.mac("A", key: "a")
            let checks = CheckedAddresses(nearbyAnswer: reason)
            let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
            store.setDiscoveredHostsForTesting([Self.nearby(mac)])
            await store.checkMacsAgain()
            #expect(store.macState(of: mac) == .known(.awake, battery: nil))
            #expect(store.lobbyRoute(for: mac) == nil)
        }
    }

    @Test("An old check with no answer keeps a newer state [control:mac-check-old]")
    func oldCheckKeepsANewerState() async throws {
        let time = Mutex<Int64>(10000)
        let checks = CheckedAddresses(isSlow: true)
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { time.withLock { $0 } }
        let check = Task { await store.checkMacs() }
        try await waitForClientCondition(label: "the check") { await checks.all.count == 1 }
        time.withLock { $0 += 5 }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        await checks.finish()
        await check.value
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
    }

    @Test("A battery sample leaves five minutes after the Mac sent it [control:battery-age]")
    func batterySampleHasItsOwnAge() async throws {
        let time = Mutex<Int64>(10000)
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: CheckedAddresses()) { time.withLock { $0 } }
        store.activeConnectedHostPublicKeyHex = mac.publicKeyHex
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        try store.noteBattery(HostBatteryState(percent: 82, isCharging: false))
        time.withLock { $0 += 299 }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        #expect(store.macState(of: mac) == .known(.awake, battery: battery))
        time.withLock { $0 += 1 }
        await store.checkMacs()
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
    }

    static func address(_ key: Character) -> String {
        "192.168.1.\(key.asciiValue ?? 0)"
    }

    static func mac(_ name: String, key: String, also remote: [String] = []) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: key, count: 64),
            endpoints: ["lan://\(address(Character(key))):47800"] + remote,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }

    static func nearby(_ mac: PairedHostRecord) -> DiscoveredLocalHost {
        DiscoveredLocalHost(
            serviceName: "A",
            domain: "local.",
            hostPublicKeyFingerprint: String(mac.publicKeyHex.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "10.0.0.7", port: 47800)
        )
    }

    static func makeStore(
        macs: [PairedHostRecord],
        checks: CheckedAddresses,
        clock: @escaping @Sendable () -> Int64
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for mac in macs {
            try await hostStore.saveHost(mac)
        }
        let store = try WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: clock,
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in try await checks.check(host) },
            bonjourCheckProber: { mac, _, _ throws(NetworkAdapterError) in
                try await checks.check("nearby \(mac.serviceName)")
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.0.10", port: 54321),
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        await store.reconcileWidgetSnapshotsOnStartup()
        return store
    }
}

actor CheckedAddresses {
    private let answering: Set<String>
    private let nearbyAnswer: NetworkAdapterError?
    private var isSlow: Bool
    private var held: Set<String>
    private(set) var all: [String] = []

    init(
        answering: Set<String> = [],
        isSlow: Bool = false,
        held: Set<String> = [],
        nearbyAnswer: NetworkAdapterError? = nil
    ) {
        self.nearbyAnswer = nearbyAnswer
        self.answering = answering.union(["nearby A"])
        self.isSlow = isSlow
        self.held = held
    }

    func finish() {
        isSlow = false
        held = []
    }

    func check(_ address: String) async throws(NetworkAdapterError) -> Int {
        all.append(address)
        while isSlow || held.contains(address) {
            await Task.yield()
        }
        if let nearbyAnswer, address == "nearby A" {
            throw nearbyAnswer
        }
        guard answering.contains(address) else {
            throw .requestTimedOut
        }
        return 4
    }
}
