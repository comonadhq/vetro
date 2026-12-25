import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("New Addresses of a Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientNewAddressTests {
    private static let home = "lan://127.0.0.1:9443"
    private static let office = "lan://10.0.0.7:47800"
    private static let node = "ts://studio.tail1234.ts.net"
    private static let tunnel = "cf://mac.example.com"

    @Test("A Session teaches the phone each new address and its date [control:new-address-saved]")
    func sessionTeachesNewAddresses() async throws {
        let phone = try await SessionPhone.start()
        try await phone.store.connect(to: phone.studio)
        phone.clock.advance(by: 86400)

        try await phone.receive(.hostAddresses(list([Self.office, Self.node, Self.tunnel], login: "owner@example.com")))
        try await phone
            .wait("new addresses") { phone.store.pairedHosts.first { $0.id == phone.studio.id }?.endpoints.count == 4 }
        await phone.stop()

        let again = try await phone.launchedAgain()
        let studio = try #require(again.store.pairedHosts.first { $0.id == phone.studio.id })
        #expect(studio.endpoints == [Self.home, Self.office, Self.node, Self.tunnel])
        #expect(studio.stableNodeID == "nStudio")
        #expect(studio.signerLoginName == "owner@example.com")
        let days = MacDetailsModel.routeRows(for: studio, in: again.store).map(\.unixSecondsAdded)
        #expect(days == [nil, 1_800_086_400, 1_800_086_400, 1_800_086_400])
        #expect(again.store.pairedHosts.first { $0.id == phone.laptop.id } == phone.laptop)
        await again.stop()
    }

    @Test("Only the list of this Session and with correct values counts [control:new-address-refused]")
    func otherListsChangeNothing() async throws {
        let phone = try await SessionPhone.start()
        try await phone.store.connect(to: phone.studio)
        let token = phone.store.activeSessionToken

        try await phone.store.handleIncomingAddresses(list([Self.home, Self.node]), token: UUID())
        try await phone.store.handleIncomingAddresses(list([Self.node, "lan://a@10.0.0.7:47800"]), token: token)
        try await phone.store.handleIncomingAddresses(list([Self.home, Self.node], login: "owner @x"), token: token)

        #expect(phone.store.pairedHosts.map(\.endpoints) == [[Self.home], [Self.home]])
        await phone.stop()
        try await phone.store.handleIncomingAddresses(list([Self.home, Self.node]), token: token)
        #expect(try await phone.launchedAgain().store.pairedHosts.map(\.endpoints) == [[Self.home], [Self.home]])
    }

    @Test(
        "A tunnel that is gone takes its sign-in with it [control:new-address-gone]"
    )
    func goneTunnelTakesItsSignIn() async throws {
        let phone = try await SessionPhone.start()
        let studio = SessionPhone.mac("Studio Mac", key: phone.studio.publicKeyHex)
        for (mac, addresses) in [
            (studio, [Self.home, Self.tunnel, "cf://shared.example.com"]),
            (phone.laptop, [Self.home, "cf://shared.example.com"])
        ] {
            try await phone.save(PairedHostRecord(
                hostName: mac.hostName,
                publicKeyHex: mac.publicKeyHex,
                endpoints: addresses,
                pairedAtUnixSeconds: 1_800_000_000,
                lastConnectedAtUnixSeconds: nil
            ))
        }
        await phone.store.loadPairedHosts()
        for name in ["mac.example.com", "shared.example.com"] {
            try await phone.store.cloudflareAuthStore.saveAccessJWT("token", forHostname: name)
        }
        try await phone.store.connect(to: #require(phone.store.pairedHosts.first { $0.id == studio.id }))
        let token = phone.store.activeSessionToken

        try await phone.store.handleIncomingAddresses(list([Self.node], paused: .tunnel), token: token)
        let whilePaused = phone.store.pairedHosts.first { $0.id == studio.id }?.endpoints.count
        try await phone.store.handleIncomingAddresses(list([Self.node]), token: token)

        #expect(whilePaused == 4)
        #expect(phone.store.pairedHosts.first { $0.id == studio.id }?.endpoints == [Self.home, Self.node])
        #expect(await phone.store.cloudflareAuth(forHostname: "mac.example.com") == .none)
        #expect(await phone.store.cloudflareAuth(forHostname: "shared.example.com") != .none)
        await phone.stop()
    }

    @Test("A typed address stays, also when the Mac never lists it [control:new-address-typed]")
    func typedAddressStays() throws {
        let typed = "lan://studio.example.net:47800"
        let first = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: [typed],
            pairedAtUnixSeconds: 7,
            lastConnectedAtUnixSeconds: nil,
            typedEndpoint: typed
        )
        var saved = first
        for number in 1 ... 4 {
            let network = try list(["lan://10.0.\(number).7:47800"])
            saved = try saved.learning(from: network, sessionRoute: .parse(Self.home), unixSeconds: 8)
            saved = try JSONDecoder().decode(PairedHostRecord.self, from: JSONEncoder().encode(saved))
        }

        #expect(saved.endpoints == ["lan://10.0.4.7:47800", typed, "lan://10.0.3.7:47800"])
    }

    @Test("The phone keeps the Mac at home and in the office, the last one first [control:new-address-networks]")
    func homeAndOfficeStay() throws {
        let (home, office) = ("lan://192.168.1.42:47800", "lan://10.0.0.7:47800")
        let first = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: [home, Self.node],
            pairedAtUnixSeconds: 7,
            lastConnectedAtUnixSeconds: nil
        )
        let atNetwork = try TransportRoute.parse(Self.home)

        let inOffice = try first.learning(from: list([office, Self.node]), sessionRoute: atNetwork, unixSeconds: 8)
        let away = try inOffice.learning(from: list([home, Self.node]), sessionRoute: .parse(Self.node), unixSeconds: 9)
        let atHome = try away.learning(from: list([home, Self.node]), sessionRoute: atNetwork, unixSeconds: 10)

        #expect(inOffice.endpoints == [office, home, Self.node])
        #expect(away == inOffice)
        #expect(atHome.endpoints == [home, office, Self.node])
        #expect(try atHome.timeAdded(of: .parse(office)) == 8)
        let dials = ClientRouteDialer.initialDialCandidateRoutes(
            from: atHome.parsedRoutes,
            preferRemoteOverLocalNetwork: false
        )
        #expect(dials.map(\.canonicalString) == [home, Self.node, office])
        #expect(atHome.routesInUse(hasTailscaleSignIn: true) == dials)
    }

    struct Failures: Sendable {
        let tunnel: NetworkAdapterError
        let oldAddress: NetworkAdapterError
        let wanted: NetworkAdapterError
    }

    nonisolated static let needsSignIn = NetworkAdapterError.cloudflareAccessUnauthorized("sign in")
    nonisolated static let noDevices = NetworkAdapterError.peerPersistenceFailed("devices")
    nonisolated static let otherMac = NetworkAdapterError.noise(.authenticationFailed)

    @Test("The answer of the Mac counts most, and silence counts least [control:new-address-reason]", arguments: [
        Failures(tunnel: needsSignIn, oldAddress: .requestTimedOut, wanted: needsSignIn),
        Failures(tunnel: needsSignIn, oldAddress: otherMac, wanted: needsSignIn),
        Failures(tunnel: needsSignIn, oldAddress: noDevices, wanted: noDevices),
        Failures(tunnel: .requestTimedOut, oldAddress: otherMac, wanted: otherMac)
    ])
    func bestReasonStays(failures: Failures) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://10.0.0.7:47800", "lan://192.168.1.42:47800", Self.tunnel],
            pairedAtUnixSeconds: 7,
            lastConnectedAtUnixSeconds: nil
        )
        try await PairedHostStore(backend: keychain).saveHost(mac)
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            "10.0.0.7:47800": .fail(.requestTimedOut),
            "cf-named": .fail(failures.tunnel),
            "192.168.1.42:47800": .fail(failures.oldAddress)
        ])
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()

        await #expect(throws: failures.wanted) { try await store.connect(to: mac) }
        #expect(await transport.dialedTargets == ["10.0.0.7:47800", "cf-named", "192.168.1.42:47800"])
    }

    @Test("Another Mac with the same Tailscale name takes no node ID away [control:new-address-node-owner]")
    func nodeIDNeedsOneAnswer() throws {
        let route = try TailnetRoute.parse(Self.node)
        let mac = { (key: String, node: String?) in
            PairedHostRecord(
                hostName: key,
                publicKeyHex: String(repeating: key, count: 64),
                endpoints: [Self.node],
                pairedAtUnixSeconds: 7,
                lastConnectedAtUnixSeconds: nil,
                stableNodeID: node
            )
        }
        #expect([mac("a", "nStudio")].stableNodeID(for: route)?.rawValue == "nStudio")
        #expect([mac("b", "nOther"), mac("a", "nStudio")].stableNodeID(for: route) == nil)
        #expect([mac("a", nil)].stableNodeID(for: route) == nil)
    }

    @Test("A saved Mac of an earlier or a damaged record stays readable [control:new-address-record]")
    func earlierRecordStaysReadable() throws {
        let key = String(repeating: "a", count: 64)
        let fields = "\"hostName\":\"Studio Mac\",\"publicKeyHex\":\"\(key)\","
            + "\"endpoints\":[\"\(Self.home)\"],\"pairedAtUnixSeconds\":7"
        for extra in ["", ",\"addressTimes\":3,\"typedEndpoint\":4", ",\"addressTimes\":{\"\(Self.home)\":9}"] {
            let record = try JSONDecoder().decode(PairedHostRecord.self, from: Data("{\(fields)\(extra)}".utf8))
            let route = try #require(record.parsedRoutes.first)
            #expect(record.timeAdded(of: route) == (extra.contains("9}") ? 9 : nil))
            #expect(record.typedEndpoint == nil)
            #expect(try JSONDecoder().decode(PairedHostRecord.self, from: JSONEncoder().encode(record)) == record)
        }
    }

    private func list(
        _ addresses: [String],
        paused: HostAddressKinds = [],
        login: String = "owner@example.com"
    ) throws -> HostAddressList {
        try HostAddressList(
            addresses: addresses,
            pausedKinds: paused,
            tailscaleNode: HostTailscaleNode(stableNodeID: "nStudio", signerLoginName: login)
        )
    }
}
