import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@Suite("Macs to Switch to", .serialized)
@MainActor
struct MacChoiceTests {
    private static let lan = "lan://192.168.1.20:47800"
    private static let tunnel = "cf://studio.example.com"

    private func mac(
        _ name: String = "Studio",
        key: String? = nil,
        group: String? = nil,
        endpoints: [String]? = nil
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(
                repeating: key ?? String(name.unicodeScalars.reduce(0) { $0 + $1.value } % 10),
                count: 64
            ),
            endpoints: endpoints ?? [Self.lan],
            pairedAtUnixSeconds: 1,
            lastConnectedAtUnixSeconds: nil,
            groupID: group
        )
    }

    private func words(_ choice: MacChoice) -> [String] {
        [String(localized: choice.detail), String(localized: choice.state)]
    }

    @Test("Each Mac shows its best route and one state [control:mac-choice-words]")
    func eachMacShowsItsBestRoute() {
        let reached = MacChoice(host: mac(), facts: .init(reach: .ready))
        #expect(words(reached) == ["Tailscale", "Ready"])
        #expect(reached.canSwitch)

        let saved = MacChoice(host: mac(endpoints: [Self.lan, Self.tunnel]), facts: .init(reach: .offline))
        #expect(words(saved) == ["Cloudflare Tunnel", "Saved"])
        #expect(saved.canSwitch)

        let offline = MacChoice(host: mac(), facts: .init(reach: .offline))
        #expect(words(offline) == ["Studio is offline in Tailscale. Make sure that it is awake.", "Offline"])
        #expect(!offline.canSwitch)

        let answered = MacChoice(host: mac(), facts: .init(reach: .offline, hasAnswered: true))
        #expect(words(answered) == ["Local Network", "Awake"])
        #expect(answered.canSwitch)

        let unreachable = MacChoice(host: mac(), facts: .init(reach: .lanOnly))
        #expect(words(unreachable) == ["Studio does not answer on this network.", "No Answer"])
        #expect(!unreachable.canSwitch)

        let search = MacChoice(host: mac(), facts: .init(reach: .findingRoute))
        #expect(words(search).last == "Finding a route")
        #expect(words(search.afterStall) == [
            "Studio did not answer through Tailscale. Make sure that Vetro runs on it.", "No Answer"
        ])
        #expect(words(offline.afterStall) == words(offline))

        let present = MacChoice(
            host: mac(endpoints: [Self.tunnel]),
            facts: .init(
                isOfSession: true,
                sessionRoute: .localNetwork(host: "a", port: 1),
                isNearby: true,
                reach: .ready
            )
        )
        #expect(words(present) == ["Local Network", "Connected"])
        #expect(present.isPresent)
        #expect(!present.canSwitch)
    }

    @Test("A Mac that sleeps or needs a sign-in shows it and cannot be chosen [control:mac-choice-known-state]")
    func knownStateStopsTheChoice() async throws {
        let store = try await store(with: [mac("Studio", endpoints: [Self.lan, Self.tunnel]), mac("Work")])
        let studio = try #require(store.pairedHosts.first { $0.hostName == "Studio" })
        func choice() throws -> MacChoice {
            try #require(store.macChoices.first { $0.id == studio.publicKeyHex })
        }
        store.noteMac(studio.publicKeyHex, is: .asleep, at: 1000)
        #expect(try words(choice()) == ["Studio went to sleep.", "Asleep"])
        #expect(try !choice().canSwitch)
        store.firstScreen.now = 1000 + 1800
        #expect(try words(choice()) == ["Cloudflare Tunnel", "Saved"])

        func miss(_ reason: MissedMac) {
            store.firstScreen.missedChecks[studio.publicKeyHex] = MissedMacChecks(
                count: 1,
                reason: reason,
                atUnixSeconds: 2800
            )
        }
        miss(.needsSignIn)
        #expect(try words(choice()) == ["Sign in to Cloudflare to see it.", "Sign in"])
        #expect(try !choice().canSwitch)
        for reason in [MissedMac.refused, .noAnswer, .outOfReach] {
            miss(reason)
            #expect(try words(choice()) == ["Cloudflare Tunnel", "Saved"])
            #expect(try choice().canSwitch)
        }

        for known in [MacState.known(.asleep, battery: nil), .missed(.needsSignIn)] {
            let nearby = MacChoice(host: studio, facts: .init(isNearby: true, reach: .lanOnly, known: known))
            #expect(words(nearby) == ["Local Network", "Ready"])
            #expect(nearby.canSwitch)
            let reached = MacChoice(host: studio, facts: .init(reach: .ready, known: known))
            #expect(words(reached) == ["Tailscale", "Ready"])
            #expect(reached.canSwitch)
        }
    }

    @Test("A Mac on this network is ready, but not over cellular [control:mac-choice-nearby-first]")
    func nearbyMacIsReady() async throws {
        let store = try await store(with: [mac("Studio"), mac("Work")])
        store.setDiscoveredHostsForTesting([DiscoveredLocalHost(
            serviceName: "Work",
            domain: "local.",
            hostPublicKeyFingerprint: String(mac("Work").publicKeyHex.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "127.0.0.1", port: 47800)
        )])
        let nearby = try #require(store.macChoices.first { $0.host.hostName == "Work" })
        #expect(words(nearby) == ["Local Network", "Ready"])
        var facts = store.functionFacts
        facts.isConnected = true
        let result = try #require(switchResults(of: store, facts: facts).first)
        #expect(result.function == .switchMac)
        #expect(result.block == nil)
        #expect(result.hits.map(\.shownMacName) == ["Studio", "Work"])
        #expect(result.hits.map(\.block) == [.macDoesNotAnswer, nil])
        facts.silentMacs = Set(store.pairedHosts.map(\.publicKeyHex))
        #expect(switchResults(of: store, facts: facts).map(\.line) == [
            "Studio and Work · This Mac does not answer now. Open This Mac to see the reason."
        ])
        facts = store.functionFacts
        facts.isConnected = true
        facts.connectedMacKey = result.hits.first?.mac?.publicKeyHex
        #expect(switchResults(of: store, facts: facts).map(\.line) == [
            "Work · Ends this Session and opens another Mac."
        ])

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
        #expect(store.macChoices.allSatisfy { !$0.canSwitch })
    }

    @Test("Each Mac is in one group, also when its group is gone [control:mac-choice-groups]")
    func eachMacIsInOneGroup() {
        let groups = [("w", "Work"), ("e", "Empty"), ("h", "Home")].map {
            DeviceGroup(id: $0.0, name: $0.1, createdAtUnixSeconds: 1)
        }
        let macs = [mac("A", group: "w"), mac("B", group: "h"), mac("C"), mac("D", group: "gone"), mac("E", group: "w")]
        let grouped = MacChoiceGroup.grouped(
            macs.map { MacChoice(host: $0, facts: .init(reach: .lanOnly)) },
            by: groups
        )
        #expect(grouped.map(\.name) == ["Home", "Work", nil])
        #expect(grouped.map { $0.choices.map(\.host.hostName) } == [["B"], ["A", "E"], ["C", "D"]])
    }

    @Test("Two Macs with one name show their addresses [control:mac-choice-same-name]")
    func equalNamesShowTheirAddresses() async throws {
        let store = try await store(with: [
            mac("Mac mini", key: "a"), mac("Mac mini", key: "b", endpoints: [Self.tunnel]), mac("Studio")
        ])
        #expect(Set(store.macChoices.map(\.name)) == [
            "Mac mini (192.168.1.20:47800)", "Mac mini (studio.example.com)", "Studio"
        ])
        var facts = store.functionFacts
        facts.isConnected = true
        #expect(Set(switchResults(of: store, facts: facts).flatMap(\.hits).map(\.shownMacName)) == [
            "Mac mini (192.168.1.20:47800)", "Mac mini (studio.example.com)", "Studio"
        ])
    }

    @Test("A Mac that answered in the last 5 minutes can be chosen [control:mac-choice-answered]")
    func macThatAnsweredCanBeChosen() async throws {
        let store = try await store(with: [mac("Studio"), mac("Work")])
        let work = mac("Work").publicKeyHex
        store.noteMac(work, is: .awake, at: 1000)
        #expect(store.macChoices.allSatisfy { !$0.canSwitch })
        store.firstScreen.localAnswers[work] = 1000
        #expect(store.macChoices.filter(\.canSwitch).map(\.id) == [work])
        store.firstScreen.now = 1000 + 300
        store.noteMac(work, is: .awake, at: 1000 + 300)
        #expect(store.macChoices.allSatisfy { !$0.canSwitch })
    }

    @Test("Commands forgets an answer that is older than 5 minutes [control:mac-choice-commands-time]")
    func commandsUsesThePresentTime() async throws {
        let clock = TestClock()
        let store = try await store(with: [mac("Studio"), mac("Work")], clock: clock)
        let work = mac("Work").publicKeyHex
        store.noteMac(work, is: .awake, at: clock.now)
        store.firstScreen.localAnswers[work] = clock.now
        #expect(!store.functionFacts.silentMacs.contains(work))
        clock.advance(by: 300)
        store.openMenuSearch()
        #expect(store.functionFacts.silentMacs.contains(work))
    }

    @Test("One paired Mac shows no list and no action [control:mac-choice-one-mac]")
    func oneMacShowsNoList() async throws {
        let store = try await store(with: [mac()])
        #expect(store.macChoices.isEmpty)
        #expect(store.macChoiceGroups.isEmpty)
        #expect(switchResults(of: store, facts: FunctionFacts()).isEmpty)
        var facts = store.functionFacts
        facts.isConnected = true
        facts.connectedMacKey = store.pairedHosts.first?.publicKeyHex
        #expect(switchResults(of: store, facts: facts).isEmpty)
    }

    @Test("The list tests a failed route and the route of a sleeping Mac again [control:switch-stale-status]")
    func listTestsAnOldRouteAgain() async throws {
        let clock = TestClock()
        let store = try await store(with: [mac("Studio"), mac("Work"), mac("Home")], clock: clock)
        let keys = store.pairedHosts.map(\.publicKeyHex)
        store.noteMac(keys[2], is: .asleep, at: clock.now)
        store.tailnetRouteTests = [keys[0]: .passed, keys[1]: .failed(reason: "old"), keys[2]: .passed]
        let refresh = Task { await store.keepMacChoicesFresh() }
        try await waitForClientCondition(label: "a new test") { store.tailnetRouteTests[keys[1]] == nil }
        #expect(store.tailnetRouteTests == [keys[0]: .passed])
        refresh.cancel()
        await refresh.value
        store.tailnetRouteTests[keys[1]] = .failed(reason: "old")
        store.openMenuSearch()
        #expect(store.tailnetRouteTests[keys[1]] == nil)
    }

    @Test(
        "End Session stays in view with five Macs [control:switch-mac-end-visible]",
        arguments: [DynamicTypeSize.large, .accessibility5]
    )
    func endSessionStaysInView(size: DynamicTypeSize) async throws {
        let store = try await store(with: ["A", "B", "C", "D", "E"].map { mac("Mac \($0)") })
        let panel = MacPanelView(
            store: store,
            hostName: "Mac A",
            actions: MacPanelActions(openFileImporter: {}, openMacDetails: {}, openSettings: {}),
            closeThen: { $0() }
        ).environment(\.dynamicTypeSize, size)
        let lines = try await recognizeRenderedLines(in: panel, size: CGSize(width: 375, height: 600), style: .light)
        let end = lines.filter { $0.text.contains("End Session") }
        #expect(!end.isEmpty, "\(lines.map(\.text))")
        #expect(end.allSatisfy { $0.midYFromTop > 0.8 }, "\(end)")
    }

    @Test("The largest text size keeps each state word whole [control:mac-choice-large-text]")
    func largeTextKeepsStateWordsWhole() async throws {
        let store = try await store(with: [mac("A"), mac("B"), mac("C", endpoints: ["ts://c.tail1a2b3.ts.net"])])
        store.tailnetNodeState = .awaitingApproval
        let list = MacChoiceList(store: store, isOpen: true) { _ in }
            .frame(width: 339)
            .environment(\.dynamicTypeSize, .accessibility5)
        let lines = try await recognizeRenderedLines(in: list, size: CGSize(width: 375, height: 1600), style: .light)
        #expect(lines.filter { $0.text == "No Answer" }.count >= 2, "\(lines.map(\.text))")
        #expect(lines.contains { $0.text == "Waiting for approval" }, "\(lines.map(\.text))")
    }

    private func switchResults(of store: WorkspaceStore, facts: FunctionFacts) -> [FunctionResult] {
        FunctionResults(query: "switch mac", macs: store.pairedHosts, facts: facts).all
    }

    private func store(
        with macs: [PairedHostRecord],
        clock: TestClock = TestClock()
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for mac in macs {
            try await hostStore.saveHost(mac)
        }
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { clock.now },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        return store
    }
}
