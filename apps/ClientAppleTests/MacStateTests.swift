import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

private let battery = MacBattery(percent: 82, isCharging: false)

@MainActor
@Suite("The first screen knows each Mac", .serialized)
struct MacStateTests {
    @Test("A fact, a missed check and the time give one state [control:mac-state-table]", arguments: [
        StateCase(.checking, checks: true),
        StateCase(.known(.awake, battery: battery), checks: false, fact: .awake, age: 299),
        StateCase(.checking, checks: true, fact: .awake, age: 300),
        StateCase(.known(.locked, battery: battery), checks: false, fact: .locked, age: 299),
        StateCase(.checking, checks: true, fact: .locked, age: 300),
        StateCase(.known(.asleep, battery: battery), checks: false, fact: .asleep, age: 299),
        StateCase(.known(.asleep, battery: nil), checks: false, fact: .asleep, age: 1799),
        StateCase(.checking, checks: true, fact: .asleep, age: 1800),
        StateCase(.checking, checks: true, fact: .awake, age: -60),
        StateCase(.missed(.noAnswer), checks: false, missed: 1, wait: 29),
        StateCase(.missed(.noAnswer), checks: true, missed: 1, wait: 30),
        StateCase(.missed(.noAnswer), checks: false, missed: 9, wait: 299),
        StateCase(.missed(.noAnswer), checks: true, missed: 9, wait: 300),
        StateCase(.missed(.needsSignIn), checks: false, missed: 1, reason: .needsSignIn, wait: 29),
        StateCase(.checking, checks: false, missed: 1, wait: 5, isRouteStarting: true),
        StateCase(.missed(.noAnswer), checks: false, missed: 2, wait: 5, isRouteStarting: true)
    ])
    private func factsGiveOneState(row: StateCase) {
        let now: Int64 = 10000
        let fact = row.fact.map { condition in
            MacFact(
                condition: condition,
                atUnixSeconds: now - row.age,
                sample: BatterySample(battery: battery, atUnixSeconds: now - row.age)
            )
        }
        let missed = row.missed.map { MissedMacChecks(count: $0, reason: row.reason, atUnixSeconds: now - row.wait) }
        let state = MacState.of(fact: fact, missed: missed, isRouteStarting: row.isRouteStarting, now: now)
        #expect(state == row.state)
        #expect(MacState.needsCheck(fact: fact, missed: missed, now: now) == row.checks)
    }

    @Test("Each answer that a Mac gives proves that it is awake [control:mac-answer]", arguments: [
        (RouteDiagnosticStatus.reachable(latencyMs: 4), MacAnswer.awake),
        (.unreachable(.hostBusy), .awake),
        (.unreachable(.differentAppVersion), .awake),
        (.authFailed(.hostRejectedClientKey), .awake),
        (.peerDeniedByHost(detail: "no"), .awake),
        (.authFailed(.hostIdentityMismatch), .missed(.noAnswer)),
        (.authFailed(.cloudflareAccessSignInRequired), .missed(.needsSignIn)),
        (.authFailed(.cloudflareAccessDenied), .missed(.refused)),
        (.unreachable(.timedOut), .missed(.noAnswer)),
        (.unreachable(.tailnetNodeNotRunning), .missed(.outOfReach))
    ])
    func eachAnswerOfAMacProvesThatItIsAwake(status: RouteDiagnosticStatus, answer: MacAnswer) {
        #expect(MacAnswer(status) == answer)
    }

    @Test("A Mac that waits is first, then the recent Sessions, then the paired order [control:mac-order]")
    func waitingAndRecentMacsComeFirst() {
        let macs = ["a", "b", "c", "d", "e"].map { Self.mac("Mac \($0)", key: $0) }
        func key(_ index: Int) -> String {
            macs[index].publicKeyHex
        }
        let sorted = MacOrder.sorted(
            macs,
            waiting: [key(4)],
            sessionEnds: [key(1): 9000, key(2): 9900, key(3): 9701],
            now: 10000
        )
        #expect(sorted.map(\.hostName) == ["Mac e", "Mac c", "Mac d", "Mac a", "Mac b"])
        #expect(MacOrder.sorted(macs, waiting: [], sessionEnds: [:], now: 10000) == macs)
    }

    @Test("Each end of a Session writes one state for the row and the widget [control:session-end-state]", arguments: [
        (SessionStop.person, false, WidgetHostPowerState.awake),
        (.person, true, .locked),
        (.macSleeps, false, .asleep),
        (.connectionDrops, false, .unknown),
        (.networkGoes, false, .unknown)
    ])
    private func eachEndWritesOneState(
        stop: SessionStop,
        isLocked: Bool,
        widget: WidgetHostPowerState
    ) async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let host = try #require(store.pairedHosts.first)
        store.macUnlockState.hostLockState = HostLockStatePayload(
            isScreenLocked: isLocked,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )
        switch stop {
        case .person:
            await store.disconnect(reason: "user disconnected")
        case .macSleeps:
            let sleep = ControlMessage.revokeSession(reason: .hostSleeping)
            try await phone.transport.enqueueInbound(WireFrame(channel: .control, payload: sleep.encode()))
        case .connectionDrops:
            await phone.transport.simulateDrop()
        case .networkGoes:
            await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        }
        try await waitForClientCondition(label: "the end") { !store.connectionState.isConnected }
        store.cancelFailover()

        #expect(store.firstScreen.sessionEnds[host.publicKeyHex] != nil)
        let condition = store.firstScreen.facts[host.publicKeyHex]?.condition.rawValue
        #expect(condition == (widget == .unknown ? nil : widget.rawValue))
        let id = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        try await waitForClientCondition(label: "the widget") {
            store.widgetSnapshotStore.loadRecovering().hosts.first { $0.id == id }?.powerState == widget
        }
    }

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
        #expect(store.macState(of: silent) == .missed(.noAnswer))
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
        #expect(store.macState(of: silent) == .missed(.noAnswer))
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

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        store.setDiscoveredHostsForTesting([
            DiscoveredLocalHost(
                serviceName: "A",
                domain: "local.",
                hostPublicKeyFingerprint: String(mac.publicKeyHex.prefix(16)),
                port: 47800,
                endpoint: .hostPort(host: "10.0.0.7", port: 47800)
            )
        ])
        await store.checkMacsAgain()
        #expect(await checks.all == ["nearby A"])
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

    @Test("One battery sample ends the watch, and an open sheet keeps it [control:battery-one-sample]")
    func oneBatterySampleEndsTheWatch() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let host = try #require(store.pairedHosts.first)
        try await waitForClientCondition(label: "the request") { await Self.watches(of: phone) == [true] }

        try await phone.transport.enqueueInbound(Self.sample(percent: 82))
        try await waitForClientCondition(label: "the end of the watch") {
            await Self.watches(of: phone) == [true, false]
        }
        #expect(store.macState(of: host) == .known(.awake, battery: MacBattery(percent: 82, isCharging: false)))

        await store.openResourceSheet()
        try await phone.transport.enqueueInbound(Self.sample(percent: 81))
        try await waitForClientCondition(label: "the second sample") {
            store.latestResourceSnapshot?.battery?.percent == 81
        }
        #expect(await Self.watches(of: phone) == [true, false, true])
        await store.disconnect(reason: "test complete")
        #expect(store.macState(of: host).battery?.percent == 81)
    }

    private static func watches(of phone: DisplayFocusClientFixture) async -> [Bool] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .setResourceWatch(isOn) = message { isOn } else { nil }
        }
    }

    private static func sample(percent: UInt8) throws -> WireFrame {
        let snapshot = try HostResourceSnapshot(
            cpuUsagePermille: 100,
            memoryUsedBytes: 1,
            memoryAvailableBytes: 1,
            memoryTotalBytes: 2,
            diskAvailableBytes: 1,
            diskTotalBytes: 2,
            uptimeSeconds: 60,
            battery: HostBatteryState(percent: percent, isCharging: false)
        )
        return try WireFrame(channel: .control, payload: ControlMessage.resourceSnapshot(snapshot).encode())
    }

    private static func address(_ key: Character) -> String {
        "192.168.1.\(key.asciiValue ?? 0)"
    }

    private static func mac(_ name: String, key: String) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: key, count: 64),
            endpoints: ["lan://\(address(Character(key))):47800"],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }

    private static func makeStore(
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
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        await store.reconcileWidgetSnapshotsOnStartup()
        return store
    }
}

private enum SessionStop {
    case person
    case macSleeps
    case connectionDrops
    case networkGoes
}

private actor CheckedAddresses {
    private let answering: Set<String>
    private(set) var all: [String] = []

    init(answering: Set<String> = []) {
        self.answering = answering.union(["nearby A"])
    }

    func check(_ address: String) throws(NetworkAdapterError) -> Int {
        all.append(address)
        guard answering.contains(address) else {
            throw .requestTimedOut
        }
        return 4
    }
}

private struct StateCase: Sendable {
    let state: MacState
    let checks: Bool
    let fact: MacCondition?
    let age: Int64
    let missed: Int?
    let reason: MissedMac
    let wait: Int64
    let isRouteStarting: Bool

    init(
        _ state: MacState,
        checks: Bool,
        fact: MacCondition? = nil,
        age: Int64 = 0,
        missed: Int? = nil,
        reason: MissedMac = .noAnswer,
        wait: Int64 = 0,
        isRouteStarting: Bool = false
    ) {
        self.state = state
        self.checks = checks
        self.fact = fact
        self.age = age
        self.missed = missed
        self.reason = reason
        self.wait = wait
        self.isRouteStarting = isRouteStarting
    }
}
