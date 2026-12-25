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
        (.unreachable(.pairedDevicesUnreadable), .awake),
        (.authFailed(.hostRejectedClientKey), .awake),
        (.peerDeniedByHost(detail: "no"), .missed(.outOfReach)),
        (.authFailed(.quickTunnelApprovalDenied), .missed(.noAnswer)),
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
        let macs = ["a", "b", "c", "d", "e"].map { MacCheckTests.mac("Mac \($0)", key: $0) }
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

    @Test("Lock Mac on an older Mac app stays Locked after the Session [control:session-end-older-mac]")
    func lockOfAnOlderMacStays() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let host = try #require(phone.store.pairedHosts.first)
        #expect(phone.store.macUnlockState.hostLockState == nil)
        phone.store.recordWidgetHostPowerState(forHostPublicKeyHex: host.publicKeyHex, powerState: .locked)
        await phone.store.disconnect(reason: "user disconnected")
        #expect(phone.store.firstScreen.facts[host.publicKeyHex]?.condition == .locked)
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
}

private enum SessionStop {
    case person
    case macSleeps
    case connectionDrops
    case networkGoes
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
