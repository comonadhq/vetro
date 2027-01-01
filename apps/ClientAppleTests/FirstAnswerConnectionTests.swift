import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("A connection uses the first address that answers", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct FirstAnswerConnectionTests {
    enum Address: Sendable {
        case answers
        case soon
        case slow
        case silent
        case refuses(NetworkAdapterError)
    }

    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let local: Address
        let tailscale: Address
        let dialed: [String]
    }

    struct NamedRecord: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let name: String
        let answer: Address
        let wanted: String
    }

    private struct Phone {
        let store: WorkspaceStore
        let mac: PairedHostRecord
        let transport: ScriptedFailoverTransport
    }

    nonisolated static let cases = [
        Case(testDescription: "at home", local: .answers, tailscale: .answers, dialed: [lan]),
        Case(testDescription: "on another Wi-Fi", local: .silent, tailscale: .answers, dialed: [node]),
        Case(testDescription: "at home with no Tailscale", local: .answers, tailscale: .silent, dialed: [lan])
    ]

    nonisolated static let lan = "192.168.1.42:47800"
    nonisolated static let node = "100.80.12.5:47800"

    @Test(
        "The Mac gets one connection at the best address that answers [control:first-answer-connection]",
        arguments: cases
    )
    func bestAddressGetsTheConnection(example: Case) async throws {
        let phone = try await phone(local: example.local, tailscale: example.tailscale)
        let begin = ContinuousClock.now

        try await phone.store.connect(to: phone.mac)

        #expect(ContinuousClock.now - begin < .seconds(4))
        #expect(await phone.transport.dialedTargets == example.dialed)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A refusal with no proof does not hide the true reason [control:first-answer-forged]")
    func forgedRefusalHidesNothing() async {
        let needsSignIn = NetworkAdapterError.cloudflareAccessUnauthorized("no sign-in")
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            "bonjour": .fail(.tailscalePeerDenied("forged")),
            Self.lan: .fail(.requestTimedOut),
            "cf-named": .fail(needsSignIn)
        ])
        let mac = Self.mac(hasTunnel: true)
        let dialer = dialer(transport: transport, local: .answers, tailscale: { nil }, discovered: .answers)
        let nearby = Self.record(named: "Studio Mac", of: mac)

        await #expect(throws: needsSignIn) {
            _ = try await dialer.dialInitialConnection(
                context: Self.connection(to: mac, over: transport, discovered: [nearby])
            )
        }
        #expect(await transport.dialedTargets == ["bonjour", Self.lan, "cf-named"])
    }

    @Test("The connecting page follows each address that Vetro dials [control:connecting-way-follows]")
    func pageFollowsTheDialedAddress() async throws {
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            Self.lan: .fail(.requestTimedOut), Self.node: .succeed(welcomeHost: "Studio Mac")
        ])
        let dialer = dialer(transport: transport, local: .answers, tailscale: {
            QuicDialEndpoint(host: "100.80.12.5", port: 47800)
        })
        let mac = Self.mac(hasTunnel: false)
        let ways = Mutex<[MacWay]>([])
        let context = try Self.connection(to: mac, over: transport) { route in
            ways.withLock { $0.append(MacWay(route)) }
        }
        _ = try await dialer.dialInitialConnection(context: context)
        #expect(ways.withLock { $0 } == [.wifi, .tailscale])

        let store = try await phone(local: .answers, tailscale: .answers).store
        let token = UUID()
        store.startAttempt(to: mac, preferredRoute: nil, token: token)
        let tailnet = try TransportRoute.parse(studioTailnetEndpoint)
        store.noteDial(over: tailnet, token: UUID())
        #expect(store.pendingConnectAttempt?.way == .wifi)
        store.noteDial(over: tailnet, token: token)
        #expect(store.pendingConnectAttempt?.way == .tailscale)
    }

    @Test("A question that the phone cancelled gives no reason [control:first-answer-cancelled]", arguments: [
        "192.168.1.9", "slow.local"
    ])
    func cancelledQuestionGivesNoReason(silentHost: String) async {
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            Self.lan: .fail(.requestTimedOut),
            "192.168.1.9:47800": .fail(.requestTimedOut)
        ])
        let mac = Self.mac(endpoints: ["lan://\(Self.lan)", "lan://\(silentHost):47800"])
        let dialer = dialer(transport: transport, local: .soon, tailscale: { nil })

        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await dialer.dialInitialConnection(context: Self.connection(to: mac, over: transport))
        }
        #expect(await transport.dialedTargets == [Self.lan, "192.168.1.9:47800"])
    }

    @Test("A refusal of the real Mac ends the search and shows its reason [control:first-answer-refused]", arguments: [
        NetworkAdapterError.unauthorizedPeer, .peerPersistenceFailed("devices")
    ])
    func refusalEndsTheSearch(refusal: NetworkAdapterError) async throws {
        let phone = try await phone(local: .refuses(refusal), tailscale: .answers)

        await #expect(throws: refusal) { try await phone.store.connect(to: phone.mac) }
        #expect(await phone.transport.dialedTargets.isEmpty)
    }

    @Test("A slow local address gets the connection when Tailscale fails [control:first-answer-slow]")
    func slowLocalAddressStillCounts() async throws {
        let phone = try await phone(local: .slow, tailscale: .answers, isTailscaleOn: false, hasTunnel: false)

        try await phone.store.connect(to: phone.mac)

        #expect(await phone.transport.dialedTargets == [Self.node, Self.lan])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A connection waits for Tailscale while it starts [control:first-answer-tailscale-start]")
    func connectionWaitsForTailscale() async throws {
        let isRunning = Mutex(false)
        let transport = ScriptedFailoverTransport(behaviorByTarget: [Self.node: .succeed(welcomeHost: "Studio Mac")])
        let dialer = dialer(
            transport: transport,
            local: .silent,
            tailscale: { isRunning.withLock { $0 } ? QuicDialEndpoint(host: "100.80.12.5", port: 47800) : nil },
            waitForTailscale: { isRunning.withLock { $0 = true } }
        )
        let mac = Self.mac(endpoints: ["lan://\(Self.lan)", studioTailnetEndpoint])

        let dialed = try await dialer.dialInitialConnection(context: Self.connection(to: mac, over: transport))

        #expect(try dialed.route == studioTailnetRoute())
    }

    @Test("A record with a saved address as its name hides nothing [control:first-answer-stranger]", arguments: [
        NamedRecord(testDescription: "a stranger, saved name", name: "studio", answer: .silent, wanted: lan),
        NamedRecord(testDescription: "the Mac in a new network", name: "atlas", answer: .answers, wanted: "bonjour")
    ])
    func equalNamesHideNothing(example: NamedRecord) async throws {
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            example.wanted: .succeed(welcomeHost: "Studio Mac")
        ])
        let mac = Self.mac(endpoints: ["lan://\(example.name):47800"])
        let nearby = Self.record(named: example.name, of: mac)
        let dialer = dialer(transport: transport, local: .answers, tailscale: { nil }, discovered: example.answer)

        _ = try await dialer.dialInitialConnection(
            context: Self.connection(to: mac, over: transport, discovered: [nearby])
        )
        _ = try await dialer.runFailoverCycle(context: Self.reconnect(to: mac, discovered: [nearby]))

        #expect(await transport.dialedTargets == [example.wanted, example.wanted])
    }

    @Test("A phone with no Tailscale sign-in waits for nothing [control:first-answer-no-sign-in]")
    func noSignInMeansNoWait() async throws {
        let tailnet = try makeTestClientTailnet(driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()))
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: false)
        let keychain = InMemoryClientKeychainBackend()
        let mac = Self.mac(endpoints: [studioTailnetEndpoint])
        try await PairedHostStore(backend: keychain).saveHost(mac)
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        let begin = ContinuousClock.now

        await #expect(throws: ClientPairingError.self) { try await store.connect(to: mac) }

        #expect(ContinuousClock.now - begin < .seconds(2))
    }

    @Test("A Mac that cannot read its devices ends only this pass of a reconnect [control:first-answer-reconnect]")
    func unreadableDevicesEndThePass() async throws {
        let transport = ScriptedFailoverTransport(behaviorByTarget: [:])
        let mac = Self.mac(hasTunnel: false)
        let refusal = NetworkAdapterError.peerPersistenceFailed("devices")

        let outcome = try await dialer(
            transport: transport,
            local: .refuses(refusal),
            tailscale: { QuicDialEndpoint(host: "100.80.12.5", port: 47800) }
        ).runFailoverCycle(context: Self.reconnect(to: mac))

        guard case let .failed(error) = outcome else {
            Issue.record("The reconnect did not end its pass: \(outcome)")
            return
        }
        #expect(error as? NetworkAdapterError == refusal)
        #expect(await transport.dialedTargets.isEmpty)
    }

    @Test("A silent IP address of a saved name leaves time for the next one [control:first-answer-two-ips]")
    func silentAddressOfANameLeavesTime() async throws {
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            "192.168.1.9:47800": .hangConnect,
            Self.lan: .succeed(welcomeHost: "Studio Mac")
        ])
        let mac = Self.mac(endpoints: ["lan://studio.local:47800"])
        let dialer = dialer(transport: transport, local: .answers, tailscale: { nil })

        let config = FailoverConfiguration(maxCycles: 1, probeTimeoutSeconds: 0.4, connectTimeoutSeconds: 0.4)
        let outcome = try await dialer.runFailoverCycle(context: Self.reconnect(to: mac, config: config))

        guard case .connected = outcome else {
            Issue.record("The phone did not reach the second IP address: \(outcome)")
            return
        }
    }

    @Test("A pairing code goes to one address at a time [control:first-answer-pairing]")
    func pairingCodeGoesToOneAddress() async throws {
        let transport = RecordingRouteTransport()
        let endpoints = ["lan://\(Self.lan)", studioTailnetEndpoint]

        _ = try await QRScannerAdapter().pairHost(
            request: .qr(ClientPairingTests.payload(endpoints: endpoints)),
            context: ClientPairingTests.tailnetPairingContext(transport: transport)
        )

        #expect(await transport.pairAttempts == [.init(host: "192.168.1.42", port: 47800)])
    }

    private func phone(
        local: Address,
        tailscale: Address,
        isTailscaleOn: Bool = true,
        hasTunnel: Bool = true
    ) async throws -> Phone {
        let keychain = InMemoryClientKeychainBackend()
        let mac = Self.mac(hasTunnel: hasTunnel)
        try await PairedHostStore(backend: keychain).saveHost(mac)
        let transport = ScriptedFailoverTransport(behaviorByTarget: [
            Self.lan: .succeed(welcomeHost: "Studio Mac"),
            Self.node: isTailscaleOn ? .succeed(welcomeHost: "Studio Mac") : .fail(.connectionFailed("closed")),
            "cf-named": .succeed(welcomeHost: "Studio Mac")
        ])
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                try await Self.answer(of: host == "192.168.1.42" ? local : tailscale)
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in try await Self.answer(of: .answers) },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.5", port: 47800),
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        return Phone(store: store, mac: mac, transport: transport)
    }

    private func dialer(
        transport: ScriptedFailoverTransport,
        local: Address,
        tailscale: @escaping @Sendable () -> QuicDialEndpoint?,
        discovered: Address = .silent,
        waitForTailscale: @escaping @Sendable () async -> Void = {}
    ) -> ClientRouteDialer {
        ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, seconds throws(NetworkAdapterError) in
                if host == "192.168.1.9" {
                    try? await Task.sleep(for: .seconds(seconds))
                    throw Task.isCancelled ? .connectionClosed : .requestTimedOut
                }
                return try await Self.answer(of: host == "192.168.1.42" ? local : .answers)
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in try await Self.answer(of: .answers) },
            bonjourCheckProber: { _, _, _ throws(NetworkAdapterError) in try await Self.answer(of: discovered) },
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { name in
                switch name {
                case "studio":
                    return ["192.168.1.42"]
                case "studio.local":
                    return ["192.168.1.9", "192.168.1.42"]
                case "slow.local":
                    try? await Task.sleep(for: .milliseconds(150))
                    return ["192.168.1.9"]
                default:
                    return [name]
                }
            },
            tailnetDialEndpoint: { _ in tailscale() },
            cloudflareAuthProvider: { _ in .none },
            waitForTailscale: waitForTailscale
        )
    }

    nonisolated static func answer(of address: Address) async throws(NetworkAdapterError) -> Int {
        let delay: Duration = switch address {
        case .answers, .refuses: .zero
        case .soon: .milliseconds(50)
        case .slow: .milliseconds(700)
        case .silent: .seconds(5)
        }
        try? await Task.sleep(for: delay)
        if case let .refuses(error) = address {
            throw error
        }
        if case .silent = address {
            throw .requestTimedOut
        }
        return 1
    }
}

private extension FirstAnswerConnectionTests {
    static func mac(hasTunnel: Bool) -> PairedHostRecord {
        mac(endpoints: ["lan://\(lan)", studioTailnetEndpoint] + (hasTunnel ? ["cf://mac.example.com"] : []))
    }

    static func mac(endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 7,
            lastConnectedAtUnixSeconds: nil
        )
    }

    static func record(named name: String, of mac: PairedHostRecord) -> DiscoveredLocalHost {
        DiscoveredLocalHost(
            serviceName: name,
            domain: "local.",
            hostPublicKeyFingerprint: String(mac.publicKeyHex.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "192.168.1.66", port: 47800)
        )
    }

    static func connection(
        to mac: PairedHostRecord,
        over transport: ScriptedFailoverTransport,
        discovered: [DiscoveredLocalHost] = [],
        onDial: @escaping @Sendable (TransportRoute) async -> Void = { _ in }
    ) throws -> InitialDialContext {
        try InitialDialContext(
            transport: transport,
            record: mac,
            identityKey: NoisePrivateKey(),
            hostKey: mac.noisePublicKey(),
            preferredRoute: nil,
            discoveredHosts: discovered,
            preferRemoteOverLocalNetwork: false,
            isActive: { true },
            onDial: onDial
        )
    }

    static func reconnect(
        to mac: PairedHostRecord,
        discovered: [DiscoveredLocalHost] = [],
        config: FailoverConfiguration = makeFastFailoverConfig(maxCycles: 1)
    ) throws -> FailoverCycleContext {
        try FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: mac,
            hostKey: mac.noisePublicKey(),
            discoveredHosts: discovered,
            config: config,
            isValid: { true },
            onAttemptingRoute: { _ in }
        )
    }
}
