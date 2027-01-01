import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("The page of a Mac asks each way", .serialized)
struct MacWaysCheckTests {
    private static let node = "100.80.0.10"
    private static let mac = MacCheckTests.mac("A", key: "a")
    private static let macWithTailscale = MacCheckTests.mac("A", key: "a", also: ["ts://a.tail1a2b3.ts.net"])

    @Test("A Mac known as asleep gets a check only when the person asks [control:mac-ways-asleep]")
    func sleepingMacIsAskedOnlyOnRequest() async throws {
        let checks = CheckedAddresses(answering: [MacCheckTests.address("a")])
        let mac = Self.mac
        let store = try await MacCheckTests.makeStore(macs: [mac], checks: checks) { 10000 }
        #expect(store.ways(to: mac).outlook == .checking)
        await store.checkWays(of: mac, for: store.wayCheckReason(of: mac, isPageOpen: false))
        #expect(await checks.all == [MacCheckTests.address("a")])
        #expect(store.ways(to: mac).outlook == .opens(.wifi))

        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .asleep)
        await store.checkWays(of: mac, for: store.wayCheckReason(of: mac, isPageOpen: false))
        #expect(await checks.all.count == 1)
        #expect(store.ways(to: mac).outlook == .asleep)
        #expect(store.ways(to: mac).rows[0].state == nil)

        await store.runConnectionCheck(for: mac)
        #expect(await checks.all.count == 2)
        #expect(store.ways(to: mac).outlook == .opens(.wifi))
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
    }

    @Test("A fast way shows its answer while another way still looks [control:mac-ways-live]")
    func fastWayDoesNotWaitForASlowOne() async throws {
        let checks = CheckedAddresses(answering: [MacCheckTests.address("a")], held: [Self.node])
        let mac = Self.macWithTailscale
        let store = try await MacCheckTests.makeStore(macs: [mac], checks: checks) { 10000 }
        store.tailnetNodeState = try .running(#require(signedInClientStatus().selfNode))
        let check = Task { await store.runConnectionCheck(for: mac) }
        try await waitForClientCondition(label: "the fast way") { store.ways(to: mac).rows[0].state == .works }
        let early = store.ways(to: mac)
        #expect(early.rows.map(\.state) == [.works, .looking, .notSetUp])
        #expect(early.outlook == .opens(.wifi))
        #expect(early.isChecking)

        await checks.finish()
        await check.value
        let late = store.ways(to: mac)
        #expect(late.rows.map(\.state) == [.works, .broken, .notSetUp])
        #expect(!late.isChecking)
    }

    @Test("The ways and the state of the Mac say the same [control:mac-ways-one-state]")
    func waysAndStateSayTheSame() async throws {
        let checks = CheckedAddresses()
        let mac = Self.mac
        let store = try await MacCheckTests.makeStore(macs: [mac], checks: checks) { 10000 }
        store.recordWidgetHostPowerState(forHostPublicKeyHex: mac.publicKeyHex, powerState: .awake)
        await store.runConnectionCheck(for: mac)
        #expect(store.ways(to: mac).outlook == .closed)
        #expect(store.macState(of: mac) == .missed(.noAnswerHere))
        #expect(store.supportDetail != nil)

        store.setDiscoveredHostsForTesting([MacCheckTests.nearby(mac)])
        await store.checkMacsAgain()
        #expect(store.macState(of: mac) == .known(.awake, battery: nil))
        #expect(store.ways(to: mac).outlook == .opens(.wifi))

        await store.runConnectionCheck(for: mac)
        let wifi = store.ways(to: mac).rows[0]
        #expect(wifi.state == .works)
        #expect(wifi.addresses.map(\.status) == [.unreachable(.timedOut)])
        #expect(wifi.routeToUse == nil)
        #expect(store.firstScreen.localAnswers == [mac.publicKeyHex: 10000])
    }

    @Test("The page and the first screen count the same silence one time [control:mac-ways-one-miss]")
    func sameSilenceCountsOneTime() async throws {
        let checks = CheckedAddresses(isSlow: true)
        let mac = Self.macWithTailscale
        let store = try await MacCheckTests.makeStore(macs: [mac], checks: checks) { 10000 }
        store.tailnetNodeState = .starting
        let list = Task { await store.checkMacs() }
        let page = Task { await store.runConnectionCheck(for: mac) }
        try await waitForClientCondition(label: "both checks") { await checks.all.count == 3 }
        await checks.finish()
        await list.value
        await page.value
        #expect(store.firstScreen.missedChecks[mac.publicKeyHex]?.count == 1)
        #expect(store.macState(of: mac) == .checking)
    }

    @Test("An answer from the previous network changes no state [control:mac-ways-old-network]")
    func lateAnswerChangesNoState() async throws {
        let checks = CheckedAddresses(answering: [MacCheckTests.address("a")], isSlow: true)
        let mac = Self.mac
        let store = try await MacCheckTests.makeStore(macs: [mac], checks: checks) { 10000 }
        await store.handleNetworkPathChange(NetworkPathSnapshot(
            isSatisfied: true, kind: .wifi, gatewayIdentifiers: ["home"]
        ))
        let check = Task { await store.runConnectionCheck(for: mac) }
        try await waitForClientCondition(label: "the question") { await !checks.all.isEmpty }
        await store.handleNetworkPathChange(NetworkPathSnapshot(
            isSatisfied: true, kind: .wifi, gatewayIdentifiers: ["cafe"]
        ))
        await checks.finish()
        await check.value
        #expect(store.macState(of: mac) == .checking)
        #expect(store.lobbyRoute(for: mac) == nil)
    }

    @Test("Use This Way Now dials only the chosen address [control:mac-ways-use]")
    func chosenAddressIsTheOnlyOne() async throws {
        let phone = try await SessionPhone.start()
        let second = "lan://127.0.0.2:9443"
        let studio = PairedHostRecord(
            hostName: phone.studio.hostName,
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: phone.studio.endpoints + [second],
            pairedAtUnixSeconds: phone.studio.pairedAtUnixSeconds,
            lastConnectedAtUnixSeconds: nil
        )
        try await phone.save(studio)
        await phone.store.loadPairedHosts()
        let route = try TransportRoute.parse(second)

        phone.store.openMac(studio, over: route)
        try await phone.wait("the Session") { phone.store.connectionState.isConnected }

        #expect(phone.store.activeTransportRoute == route)
        #expect(phone.shelf.count == 1)
        #expect(phone.store.ways(to: studio).outlook == .inUse(.wifi))
        await phone.stop()
    }
}
