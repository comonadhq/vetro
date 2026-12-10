import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

extension ClientTailscaleTests {
    struct LapsedTailnetSession {
        let store: WorkspaceStore
        let transport: RecordingRouteTransport
        let host: PairedHostRecord
    }

    @Test("A Free Client pairs its first Host over a tailnet route and dials it over the tailnet")
    func freeClientPairsAndDialsItsFirstHostOverTheTailnet() async throws {
        let transport = try RecordingRouteTransport(incomingFrames: [makeWelcomeFrame(hostName: "Studio Mac")])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let tailnetOnlyURI = try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [studioTailnetEndpoint],
            hostName: "Studio Mac"
        ).encodeURI()

        let paired = try await store.pairWithQRURI(tailnetOnlyURI)
        try await store.connect(to: paired)
        await transport.waitUntilReceiveWaits()

        let tailnetDial = RecordingRouteTransport.DialAttempt(host: "100.80.0.10", port: 54321)
        #expect(store.entitlementSnapshot.tier == .free)
        #expect(await transport.pairAttempts == [tailnetDial])
        #expect(await transport.connectAttempts == [tailnetDial])
        #expect(try store.activeTransportRoute == studioTailnetRoute())
        #expect(store.connectionState.isConnected)
        #expect(store.upgradePromptReason == nil)
        await store.disconnect(reason: "done")
    }

    @Test("Free extra-Host tailnet dials and pairing start 0 transports [control:client-tailscale-tier-gate]")
    func freeExtraHostTailnetDialsStartNoTransport() async throws {
        let startedTransports = Mutex(0)
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in
                startedTransports.withLock { $0 += 1 }
                return RecordingRouteTransport()
            }
        )
        await store.refreshEntitlement()
        let extraKey = NoisePrivateKey().publicKey
        let extra = try await saveIncludedAndExtraHosts(in: store, extraKey: extraKey).extra
        let extraRoute = try #require(extra.tailscaleRoute)
        let extraPairingURI = try PairingPayload(
            hostPublicKey: extraKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [extraTailnetEndpoint],
            hostName: "MacBook Pro"
        ).encodeURI()

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            try await store.connect(to: extra, preferredRoute: extraRoute)
        }
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        store.upgradePromptReason = nil
        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            try await store.connect(to: extra)
        }
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        store.upgradePromptReason = nil
        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            _ = try await store.pairWithQRURI(extraPairingURI)
        }
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        #expect(startedTransports.withLock { $0 } == 0)
    }

    @Test("A Free re-pair of the included Host keeps its first pairing time, so it keeps the tailnet slot")
    func freeRepairKeepsTheIncludedHost() async throws {
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in RecordingRouteTransport() },
            clock: { 3000 }
        )
        await store.refreshEntitlement()
        let hosts = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey)
        let repairURI = try PairingPayload(
            hostPublicKey: hosts.included.noisePublicKey(),
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 4000,
            endpoints: [studioTailnetEndpoint],
            hostName: "Studio Mac"
        ).encodeURI()

        let repaired = try await store.pairWithQRURI(repairURI)

        #expect(repaired.pairedAtUnixSeconds == 1000)
        #expect(store.hostAllowance(forHostPublicKeyHex: hosts.included.publicKeyHex) == .free(.included))
        #expect(try store.access(to: hosts.included, over: studioTailnetRoute()) == .allowed)
        #expect(store.hostAllowance(forHostPublicKeyHex: hosts.extra.publicKeyHex) == .free(.extra))
    }

    @Test("On Free, a LAN timeout to an extra Host makes Connect open the upgrade sheet for its tailnet route")
    func freeExtraHostLANTimeoutOpensTheUpgradeSheet() async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.40": .requestTimedOut])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let extra = try await saveIncludedAndExtraHosts(
            in: store,
            extraKey: NoisePrivateKey().publicKey,
            extraEndpoints: ["lan://192.168.1.40:54321", extraTailnetEndpoint]
        ).extra

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            try await store.connect(to: extra)
        }
        #expect(await transport.connectAttempts == [.init(host: "192.168.1.40", port: 54321)])
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
    }

    @Test("On Free, failover to an extra Host that runs out on LAN ends with the upgrade sheet for its tailnet route")
    func freeExtraHostFailoverExhaustionOpensTheUpgradeSheet() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.0.10", port: 54321),
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, sleeper: { _ in })
        )
        await store.refreshEntitlement()
        let extra = try await saveIncludedAndExtraHosts(
            in: store,
            extraKey: NoisePrivateKey().publicKey,
            extraEndpoints: ["lan://192.168.1.40:54321", extraTailnetEndpoint]
        ).extra

        store.beginAutomaticFailover(for: extra, reason: "LAN lost")
        try await waitUntilFailoverCondition {
            if case .exhausted = store.failoverStatus {
                return true
            }
            return false
        }

        let detail = ClientPairingError.routeNeedsPersonal(.extraHost).userMessage
        #expect(store.failoverStatus == .exhausted(hostName: "MacBook Pro", detail: detail))
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
    }

    @Test(
        "The Tailscale page names the included Mac on Free with 2 Hosts and each paired Mac on Personal",
        arguments: [
            (
                ClientSubscriptionTier.free,
                "Sign in once on this device. Vetro then reaches Studio Mac from anywhere.",
                "Turn on remote access to reach Studio Mac from anywhere."
            ),
            (
                .personalLifetime,
                "Sign in once on this device. Vetro then reaches your paired Macs from anywhere.",
                "Turn on remote access to reach your Macs from anywhere."
            )
        ]
    )
    func tailnetPageCopyNamesWhatTheTierReaches(tier: ClientSubscriptionTier, signInLine: String, offLine: String)
        async throws {
        let billingClient = CountingStoreKitClient()
        if tier == .personalLifetime {
            billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        }
        let store = try makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in RecordingRouteTransport() },
            tailnetSettings: makeIsolatedTailnetSettings()
        )
        await store.refreshEntitlement()
        _ = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey)

        #expect(store.entitlementSnapshot.tier == tier)
        #expect(String(localized: store.tailnetPageStatus().line) == signInLine)
        await store.setRemoteAccessOn(false)
        #expect(String(localized: store.tailnetPageStatus().line) == offLine)
    }

    @Test("On Free, the upgrade prompt for an extra Host names the included Mac")
    func extraHostPromptNamesTheIncludedMac() async throws {
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in RecordingRouteTransport() }
        )
        await store.refreshEntitlement()
        let extra = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey).extra
        let extraRoute = try #require(extra.tailscaleRoute)

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            try await store.connect(to: extra, preferredRoute: extraRoute)
        }

        let headline = try String(localized: #require(store.upgradePromptReason?.headline))
        #expect(headline.contains("Studio Mac"), "\(headline)")
    }

    @Test("A lapse to Free keeps the active tailnet Session of the included Host")
    func lapseKeepsTheIncludedHostTailnetSession() async throws {
        let lapsed = try await connectOverTailnetThenLapse(toExtraHost: false)

        #expect(lapsed.store.entitlementSnapshot.tier == .free)
        #expect(lapsed.store.connectionState.isConnected)
        #expect(lapsed.store.activeTransportRoute == lapsed.host.tailscaleRoute)
        #expect(lapsed.store.upgradePromptReason == nil)
        #expect(await lapsed.transport.closeCount == 0)
        await lapsed.store.disconnect(reason: "done")
    }

    @Test("A lapse to Free ends the active tailnet Session of an extra Host and keeps both Hosts")
    func lapseEndsTheExtraHostTailnetSession() async throws {
        let lapsed = try await connectOverTailnetThenLapse(toExtraHost: true)

        #expect(lapsed.store.entitlementSnapshot.tier == .free)
        #expect(lapsed.store.connectionState == .disconnected)
        #expect(lapsed.store.activeTransportRoute == nil)
        #expect(lapsed.store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        #expect(lapsed.store.pairedHosts.count == 2)
    }

    @Test(
        "The Client node runs on Free in the foreground and stops in the background on Free and Personal",
        arguments: [ClientSubscriptionTier.free, .personalLifetime]
    )
    func clientNodeRunsOnFreeAndStopsInTheBackground(tier: ClientSubscriptionTier) async throws {
        let billingClient = CountingStoreKitClient()
        if tier == .personalLifetime {
            billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        }
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let keychain = InMemoryClientKeychainBackend()
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: billingClient
            ),
            enableBonjour: false,
            clock: { 1500 },
            clientTailnet: makeTestClientTailnet(driver: driver),
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: true),
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()

        await store.enqueueTailnetPolicy(presence: .foreground).value
        #expect(store.entitlementSnapshot.tier == tier)
        #expect(store.tailnetCommand == .run)
        #expect(await driver.openNodeSockets == 1)

        await store.enqueueTailnetPolicy(presence: .background).value
        #expect(store.tailnetCommand == .stop)
        #expect(await driver.openNodeSockets == 0)
    }

    @Test("On Free the first Host card offers sign-in, an extra Host card offers Upgrade, and only the first is probed")
    func freeShowsTailscaleReachOfTheIncludedHost() async throws {
        let probedHosts = Mutex<[String]>([])
        let store = try makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient(),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            transportFactory: { _ in RecordingRouteTransport() },
            prober: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                return 4
            },
            tailnetSettings: makeIsolatedTailnetSettings()
        )
        await store.refreshEntitlement()
        let hosts = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey)

        #expect(store.tailnetPageStatus().action == .signIn)
        let includedReach = store.tailnetReach(for: hosts.included)
        let extraReach = store.tailnetReach(for: hosts.extra)
        let includedCard = TailnetJoinCard(reach: includedReach, hostName: "Studio Mac", isStalled: false)
        let extraCard = TailnetJoinCard(reach: extraReach, hostName: "MacBook Pro", isStalled: false)
        #expect(includedCard?.action?.title == "Sign in to your tailnet")
        #expect(extraCard?.action == .upgrade(.extraHost))

        await store.runConnectionCheck(for: hosts.included, timeoutSeconds: 2.0)
        #expect(store.diagnosticResults.map(\.status) == [.reachable(latencyMs: 4)])
        await store.runConnectionCheck(for: hosts.extra, timeoutSeconds: 2.0)
        #expect(store.diagnosticResults.map(\.status) == [ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost)])
        #expect(probedHosts.withLock { $0 } == ["100.80.0.10"])
    }

    @Test("A lapse during a held Tailscale handshake to an extra Host aborts the Session before activation")
    func personalExpiryDuringSuspendedTailscaleHandshake() async throws {
        let nowState = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
        let billingClient = CountingStoreKitClient()
        let expiry = Date(timeIntervalSince1970: 1_700_000_060)
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        let transport = RecordingRouteTransport(holdNextConnect: true)
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let host = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey).extra

        let tsRoute = try #require(host.tailscaleRoute)
        let connectTask = Task { @MainActor in
            try await store.connect(to: host, preferredRoute: tsRoute)
        }
        await transport.waitForConnectEntry()
        nowState.withLock { $0 = expiry.addingTimeInterval(1) }
        await transport.releaseHeldConnect()

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            try await connectTask.value
        }
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        #expect(store.activeTransportRoute == nil)
        #expect(store.connectionState.isConnected == false)
        #expect(await transport.closeCount >= 1)
    }

    func connectOverTailnetThenLapse(toExtraHost: Bool) async throws -> LapsedTailnetSession {
        let nowState = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
        let expiry = Date(timeIntervalSince1970: 1_700_000_060)
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        let transport = try RecordingRouteTransport(incomingFrames: [makeWelcomeFrame(hostName: "Studio Mac")])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let hosts = try await saveIncludedAndExtraHosts(in: store, extraKey: NoisePrivateKey().publicKey)
        let host = toExtraHost ? hosts.extra : hosts.included
        let route = try #require(host.tailscaleRoute)
        try await store.connect(to: host, preferredRoute: route)
        await transport.waitUntilReceiveWaits()
        #expect(store.connectionState.isConnected)
        #expect(store.activeTransportRoute == host.tailscaleRoute)

        nowState.withLock { $0 = expiry.addingTimeInterval(1) }
        billingClient.setVerifiedEntitlements([])
        await store.refreshEntitlement()
        return LapsedTailnetSession(store: store, transport: transport, host: host)
    }

    func saveIncludedAndExtraHosts(
        in store: WorkspaceStore,
        extraKey: NoisePublicKey,
        extraEndpoints: [String] = [extraTailnetEndpoint]
    ) async throws -> (included: PairedHostRecord, extra: PairedHostRecord) {
        let included = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let extra = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: extraKey.hexString,
            endpoints: extraEndpoints,
            pairedAtUnixSeconds: 1100,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(included)
        try await store.hostStore.saveHost(extra)
        await store.loadPairedHosts()
        return (included, extra)
    }
}
