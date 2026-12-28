import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

extension MacCheckTests {
    private static func wifi(_ gateway: String) -> NetworkPathSnapshot {
        NetworkPathSnapshot(isSatisfied: true, kind: .wifi, gatewayIdentifiers: [gateway])
    }

    @Test("A new network and a new start ask each Mac one more time [control:mac-check-again]")
    func otherNetworkAsksAgain() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let (mac, silent) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"))
        let store = try await Self.makeStore(macs: [mac, silent], checks: checks) { 10000 }
        await store.handleNetworkPathChange(Self.wifi("home"))
        await store.checkMacs()
        #expect(store.macChoices.map(\.canSwitch) == [true, false])
        #expect(store.lobbyRoute(for: mac) == mac.parsedRoutes.first)
        #expect(store.lobbyRoute(for: silent) == nil)
        await store.handleNetworkPathChange(NetworkPathSnapshot(
            isSatisfied: true, kind: .wifi, interfaceIdentifiers: ["en0"], gatewayIdentifiers: ["home"]
        ))
        #expect(store.macChoices.map(\.canSwitch) == [true, false])

        await store.handleNetworkPathChange(Self.wifi("cafe"))
        #expect(store.lobbyRoute(for: mac) == nil)
        #expect(store.macChoices.map(\.canSwitch) == [false, false])
        #expect(await checks.all.count { $0 == Self.address("a") } == 1)
        await store.checkMacs()
        await store.checkMacs()
        #expect(await checks.all.count { $0 == Self.address("a") } == 2)
        #expect(store.macChoices.map(\.canSwitch) == [true, false])

        let id = WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex)
        try await waitForClientCondition(label: "the saved state") {
            store.widgetSnapshotStore.loadRecovering().hosts.first { $0.id == id }?.powerState == .awake
        }
        store.firstScreen = FirstScreenRuntime()
        store.restoreMacFacts()
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
        #expect(store.macChoices.map(\.canSwitch) == [false, false])
        await store.checkMacs()
        await store.checkMacs()
        #expect(await checks.all.count { $0 == Self.address("a") } == 3)
        #expect(store.macChoices.map(\.canSwitch) == [true, false])
    }

    @Test("A check with no network keeps the question for the next network [control:mac-check-offline]")
    func checkWithNoNetworkKeepsTheQuestion() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let (mac, silent) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"))
        let store = try await Self.makeStore(macs: [mac, silent], checks: checks) { 10000 }
        await store.handleNetworkPathChange(Self.wifi("home"))
        await store.checkMacs()
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        await store.checkMacs()

        await store.handleNetworkPathChange(Self.wifi("cafe"))
        #expect(store.macChoices.map(\.canSwitch) == [false, false])
        await store.checkMacs()

        #expect(await checks.all.count { $0 == Self.address("a") } == 2)
        #expect(store.macChoices.map(\.canSwitch) == [true, false])
    }

    @Test("The 5 minutes start again with each answer [control:mac-check-renew]")
    func eachAnswerStartsTheTimeAgain() async throws {
        let time = Mutex<Int64>(10000)
        let (mac, silent) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"))
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let store = try await Self.makeStore(macs: [mac, silent], checks: checks) { time.withLock { $0 } }
        await store.checkMacs()
        time.withLock { $0 += 240 }
        await store.checkMacsAgain()
        for (seconds, canSwitch) in [(299, true), (1, false)] as [(Int64, Bool)] {
            time.withLock { $0 += seconds }
            store.openMenuSearch()
            #expect(store.macChoices.map(\.canSwitch) == [canSwitch, false])
        }
    }

    @Test("A Mac that answers only over Tailscale did not answer on this network [control:mac-check-local]")
    func onlyALocalAnswerCounts() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a"), "100.80.0.10"])
        let (here, away) = (Self.mac("A", key: "a"), Self.mac("B", key: "b", also: ["ts://b.tail1a2b3.ts.net"]))
        let store = try await Self.makeStore(macs: [here, away], checks: checks) { 10000 }
        await store.checkMacs()
        #expect(store.macState(of: away) == .known(.awake, battery: nil))
        #expect(store.lobbyRoute(for: away) == away.parsedRoutes.last)
        #expect(store.lobbyRoute(for: here)?.isLocalNetwork == true)
        #expect(store.firstScreen.localAnswers == [here.publicKeyHex: 10000])
        #expect(store.macChoices.filter(\.canSwitch).map(\.id) == [here.publicKeyHex])
    }

    @Test("A route expires independently of newer battery and power samples")
    func routeExpiry() async throws {
        let time = Mutex<Int64>(10000)
        let mac = Self.mac("A", key: "a")
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let store = try await Self.makeStore(macs: [mac], checks: checks) { time.withLock { $0 } }
        await store.checkMacs()
        #expect(store.lobbyRoute(for: mac) == mac.parsedRoutes.first)
        time.withLock { $0 += 301 }
        store.noteMac(mac.publicKeyHex, is: .awake, at: 10301)
        #expect(store.lobbyRoute(for: mac) == nil)
        await store.checkMacsAgain()
        store.noteMac(mac.publicKeyHex, is: .asleep, at: 10302)
        #expect(store.lobbyRoute(for: mac) == nil)
        store.forgetMac(mac.publicKeyHex)
        #expect(store.firstScreen.routes.isEmpty)
    }

    @Test("An answer from the previous Wi-Fi network cannot light the route")
    func lateRoute() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a")], isSlow: true)
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
        await store.handleNetworkPathChange(Self.wifi("home"))
        let work = Task { await store.checkMacs() }
        try await waitForClientCondition(label: "probe") { await !checks.all.isEmpty }
        await store.handleNetworkPathChange(Self.wifi("cafe"))
        await checks.finish()
        await work.value
        #expect(store.lobbyRoute(for: mac) == nil)
    }

    @Test("An old check does not remove a newer answer on this network [control:mac-check-old-answer]")
    func oldCheckKeepsANewerAnswer() async throws {
        let time = Mutex<Int64>(10000)
        let checks = CheckedAddresses(isSlow: true)
        let (mac, other) = (Self.mac("A", key: "a"), Self.mac("B", key: "b"))
        let store = try await Self.makeStore(macs: [mac, other], checks: checks) { time.withLock { $0 } }
        let check = Task { await store.checkMacs() }
        try await waitForClientCondition(label: "the checks") { await checks.all.count == 2 }
        time.withLock { $0 += 5 }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        store.firstScreen.localAnswers[mac.publicKeyHex] = 10005
        await checks.finish()
        await check.value
        #expect(store.firstScreen.localAnswers == [mac.publicKeyHex: 10005])
        #expect(store.macChoices.map(\.canSwitch) == [true, false])
    }

    @Test("A Mac that went to sleep gets no new question, and its card stays [control:mac-check-asleep]")
    func sleepingMacGetsNoQuestion() async throws {
        let checks = CheckedAddresses(answering: [Self.address("a")])
        let mac = Self.mac("A", key: "a")
        let store = try await Self.makeStore(macs: [mac], checks: checks) { 10000 }
        store.firstScreen.unconfirmed = [mac.publicKeyHex]
        store.showSessionEnd(.macSlept, of: mac)
        await store.checkMacs()
        #expect(await checks.all.isEmpty)
        #expect(store.macState(of: mac) == .known(.asleep, battery: nil))
        #expect(store.endedSession?.end == .macSlept)
    }
}
