import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Remote Setup Window State")
@MainActor
struct HostRemoteSetupTests {
    @Test("Each Tailnet Node state gives exactly one Remote Setup action and one plain line")
    func eachNodeStateMapsToOneActionAndLine() throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let waitingURL = try #require(URL(string: "https://login.tailscale.com/a/4d5e6f"))
        let signIn = RemoteSetupStep(line: "Not signed in", action: .signIn, showsProgress: false)
        let renew = RemoteSetupStep(line: "Sign-in expired", action: .renew, showsProgress: false)
        let cases: [(TailnetNodeState, RemoteSetupStep)] = try [
            (.stopped, signIn),
            (.signedOut(.notSignedIn), signIn),
            (.starting, RemoteSetupStep(line: "Contacting Tailscale", action: .cancel, showsProgress: true)),
            (
                .awaitingLogin(signInURL, reason: .notSignedIn),
                RemoteSetupStep(line: "Finish sign-in in your browser", action: .cancel, showsProgress: true)
            ),
            (
                .awaitingApproval,
                RemoteSetupStep(line: "Waiting for approval", action: .openAdminConsole, showsProgress: false)
            ),
            (.signedOut(.keyExpired), renew),
            (.awaitingLogin(waitingURL, reason: .keyExpired), renew),
            (
                .running(makeTailnetSelf()),
                RemoteSetupStep(line: "Signed in as owner@example.com", action: .signOut, showsProgress: false)
            ),
            (
                .failed(.controlUnreachable),
                RemoteSetupStep(
                    line: "Vetro cannot reach Tailscale. Check the internet connection.",
                    action: .retry,
                    showsProgress: false
                )
            ),
            (
                .failed(.stateUnreadable),
                RemoteSetupStep(
                    line: "Vetro cannot read the saved tailnet state.",
                    action: .signInAgain,
                    showsProgress: false
                )
            ),
            (
                .failed(.library(code: 7)),
                RemoteSetupStep(line: "The tailnet node stopped. Try again.", action: .retry, showsProgress: false)
            )
        ]

        for (state, expected) in cases {
            let step = remoteSetupStep(for: state, openedSignInURL: signInURL, hasStoredSignIn: false, isHosting: false)
            #expect(step == expected, "step for \(state)")
        }
    }

    @Test(
        "Connection rows come from the node status and show Never when sign-in never expires",
        arguments: [
            (nil, "Never"),
            (Date(timeIntervalSince1970: 1_811_808_000), "1 Jun 2027")
        ] as [(Date?, String)]
    )
    func connectionRowsShowExpiryDateOrNever(keyExpiry: Date?, expiryText: String) throws {
        let status = try makeRunningTailnetStatus(selfNode: makeTailnetSelf(keyExpiry: keyExpiry))
        let expiryFormat = Date.FormatStyle(
            date: .abbreviated,
            time: .omitted,
            locale: Locale(identifier: "en_GB"),
            timeZone: .gmt
        )

        let rows = remoteSetupConnectionRows(from: status, expiryFormat: expiryFormat)

        #expect(rows == [
            RemoteSetupRow(title: "Account", value: "owner@example.com"),
            RemoteSetupRow(title: "Tailnet address", value: "100.64.0.1"),
            RemoteSetupRow(title: "Sign-in expires", value: expiryText),
            RemoteSetupRow(title: "Home relay", value: "lhr")
        ])
    }

    @Test("A paired Client shows its node name and path word from the peer status")
    func pairedClientRowsShowNodeNameAndPath() throws {
        let direct = try TailnetStableNodeID(validating: "CLIENTA1")
        let missing = try TailnetStableNodeID(validating: "CLIENTB2")
        let peers = [
            makePairedPeer(name: "iPhone 17 Pro", tailnetNodeID: direct),
            makePairedPeer(name: "iPad Air", tailnetNodeID: missing),
            makePairedPeer(name: "Office iPhone", tailnetNodeID: nil)
        ]
        let status = try makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [
                TailnetPeerStatus(
                    stableNodeID: direct,
                    hostName: "iPhone",
                    dnsName: "iphone-17-pro-vetro.tail1a2b3.ts.net.",
                    pathInput: TailnetPeerPathInput(
                        isOnline: true,
                        currentAddress: "203.0.113.5:41641",
                        peerRelayAddress: nil,
                        isActive: true
                    ),
                    lastPing: nil
                )
            ]
        )

        let rows = remoteSetupPairedClientRows(peers: peers, status: status)

        #expect(rows.map(\.deviceName) == ["iPhone 17 Pro", "iPad Air", "Office iPhone"])
        #expect(rows.map(\.nodeName) == ["iphone-17-pro-vetro", nil, nil])
        #expect(rows.map(\.pathWord) == ["Direct", "Offline", nil])
    }

    @Test("A pending sign-in URL opens in the browser once, and only while the window shows")
    func pendingSignInURLOpensOnceWhileWindowShows() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let opened = Mutex<[URL]>([])
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )

        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))
        #expect(opened.withLock { $0 }.isEmpty)

        await controller.remoteSetupDidOpen()
        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))
        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))

        #expect(opened.withLock { $0 } == [signInURL])
    }

    @Test("Hosting starts no Tailnet Node before Sign In, and after the node runs once the next launch starts it")
    func hostingStartsNodeOnlyAfterItRanOnce() async throws {
        let settings = try makeIsolatedHostTailnetSettings()
        let runningStatus = try makeRunningTailnetStatus(selfNode: makeTailnetSelf())
        let firstDriver = HostFakeTailnetDriver(status: .success(runningStatus))
        let firstLaunch = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: firstDriver),
            tailnetSettings: settings
        )
        try await firstLaunch.startHosting(port: 0)
        let callsBeforeSignIn = await firstDriver.calls

        await firstLaunch.performRemoteSetupAction(.signIn)
        try await waitUntilMain { firstLaunch.remoteSetup.nodeState.runningNode != nil }
        await firstLaunch.stopHosting()
        let nextDriver = HostFakeTailnetDriver(status: .success(runningStatus))
        let nextLaunch = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: nextDriver),
            tailnetSettings: settings
        )
        try await nextLaunch.startHosting(port: 0)

        #expect(callsBeforeSignIn.contains(.start) == false)
        #expect(await nextDriver.calls.filter { $0 == .start }.count == 1)
        await nextLaunch.stopHosting()
    }

    @Test("Renewing the Remote Setup pairing code leaves a Manual Details offer from the menu bar in place")
    func offerRenewalKeepsManualDetailsOffer() async throws {
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        try await controller.startHosting(port: 0)
        try controller.applyTailnetNodeState(.running(makeTailnetSelf()))
        let manual = try await controller.beginPairing(mode: .manualDetails)

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await controller.keepPairingOfferFresh() }
            group.addTask { try await Task.sleep(for: .milliseconds(500)) }
            try await group.next()
            group.cancelAll()
        }

        #expect(controller.activePairingOffer == manual)
        await controller.stopHosting()
    }

    @Test("The Pair Device code renews on the local network path when its ticket expires")
    func pairingOfferRenewsOnTheLocalNetworkPath() async throws {
        let now = Mutex<Int64>(1_800_000_000)
        let controller = makeRemoteSetupHost(hostTailnet: nil, clock: { now.withLock { $0 } })
        try await controller.startHosting(port: 0)
        let expired = try await controller.beginPairing(mode: .qrCode)
        let renewedAt = now.withLock { clock in
            clock += PairingTicket.defaultTTLSeconds
            return clock
        }

        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { hasReplacedPairingOffer(expired, on: controller) }
        renewal.cancel()
        try await renewal.value

        let renewed = try #require(controller.activePairingOffer)
        #expect(renewed.mode == .qrCode)
        #expect(renewed.ticket.ticketID != expired.ticket.ticketID)
        #expect(renewed.ticket.expiresAtUnixSeconds == renewedAt + PairingTicket.defaultTTLSeconds)
        await controller.stopHosting()
    }

    @Test("The Pair Device code renews while valid when it lacks the current tunnel route")
    func pairingOfferRenewsWhenATunnelRouteStarts() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        let withoutTunnel = try await controller.beginPairing(mode: .qrCode)
        let tunnel = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        controller.cloudflareState.activeRoute = tunnel

        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { hasReplacedPairingOffer(withoutTunnel, on: controller) }
        renewal.cancel()
        try await renewal.value

        #expect(controller.activePairingOffer?.advertisedRoutes == withoutTunnel.advertisedRoutes + [tunnel])
        await controller.stopHosting()
    }

    @Test("A Manual Details offer from the menu bar stays in place when the node signs in after it shows")
    func manualDetailsOfferStaysWhenTheNodeSignsIn() async throws {
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let manual = try await controller.beginPairing(mode: .manualDetails)
        try await driver.setStatus(.success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))

        await controller.performRemoteSetupAction(.signIn)
        try await waitUntilMain { controller.tailnetAdvert != nil }
        await controller.renewStaleQRCodeOffer()

        #expect(controller.activePairingOffer == manual)
        await controller.stopHosting()
    }

    @Test("A new pairing offer drops the expired tickets of earlier offers and keeps the live one")
    func newPairingOfferDropsExpiredTickets() async throws {
        let now = Mutex<Int64>(1_800_000_000)
        let controller = try makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            clock: { now.withLock { $0 } }
        )
        try await controller.startHosting(port: 0)
        let expired = try await controller.beginPairing(mode: .qrCode)
        now.withLock { $0 += PairingTicket.defaultTTLSeconds }

        let live = try await controller.beginPairing(mode: .qrCode)

        let consumeTime = now.withLock { $0 }
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            try await controller.pairingRegistry.consume(
                ticketID: expired.ticket.ticketID,
                nowUnixSeconds: consumeTime
            )
        }
        let consumed = try await controller.pairingRegistry.consume(
            ticketID: live.ticket.ticketID,
            nowUnixSeconds: consumeTime
        )
        #expect(consumed == live.ticket)
        await controller.stopHosting()
    }

    @Test("With the window closed, the menu bar says Not signed in until Vetro opens the sign-in page")
    func closedWindowSummarySaysNotSignedInUntilThePageOpens() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let opened = Mutex<[URL]>([])
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )
        try await controller.startHosting(port: 0)

        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))
        #expect(controller.tailscaleStatusSummary == "Not signed in")
        #expect(opened.withLock { $0 }.isEmpty)

        await controller.remoteSetupDidOpen()
        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))
        #expect(controller.tailscaleStatusSummary == "Finish sign-in in your browser")
        #expect(opened.withLock { $0 } == [signInURL])
        await controller.remoteSetupDidClose()
        await controller.stopHosting()
    }

    @Test("The first launch opens Remote Setup once, and not when a named tunnel route is saved")
    func firstLaunchOpensRemoteSetupOnceUnlessARouteIsSaved() throws {
        try withPrivateTestDefaults(prefix: "remote-setup") { defaults in
            let savedStore = HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
            try savedStore.save(
                config: HostCloudflareNamedConfig(hostname: "mac.example.com"),
                tunnelToken: "cf-secret-token"
            )
            let savedRouteHost = try makeRemoteSetupHost(
                hostTailnet: nil,
                tailnetSettings: makeIsolatedHostTailnetSettings(),
                cloudflareConfigStore: savedStore
            )
            let newHost = try makeRemoteSetupHost(
                hostTailnet: nil,
                tailnetSettings: makeIsolatedHostTailnetSettings(),
                cloudflareConfigStore: HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
            )

            let opensWithSavedRoute = HostAppBootstrap.claimFirstLaunchRemoteSetup(
                for: savedRouteHost,
                environment: [:],
                userDefaults: defaults
            )
            let opensOnFirstLaunch = HostAppBootstrap.claimFirstLaunchRemoteSetup(
                for: newHost,
                environment: [:],
                userDefaults: defaults
            )
            let opensOnNextLaunch = HostAppBootstrap.claimFirstLaunchRemoteSetup(
                for: newHost,
                environment: [:],
                userDefaults: defaults
            )

            #expect([opensWithSavedRoute, opensOnFirstLaunch, opensOnNextLaunch] == [false, true, false])
        }
    }
}

extension HostRemoteSetupTests {
    @Test("Remote Setup only opens pinned sign-in pages [control:host-pinned-sign-in]", arguments: [
        "http://login.tailscale.com/a/test",
        "file:///a/test",
        "https://example.org/a/test",
        "https://login.tailscale.com/admin/machines",
        "https://login.tailscale.com/a/test?source=other"
    ])
    func rejectsUntrustedSignInPage(_ text: String) async throws {
        let rejected = try #require(URL(string: text))
        let accepted = try #require(URL(string: "https://login.tailscale.com/a/valid_1-A"))
        let opened = Mutex<[URL]>([])
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )
        controller.applyTailnetNodeState(.awaitingLogin(rejected, reason: .notSignedIn))
        await controller.remoteSetupDidOpen()
        controller.applyTailnetNodeState(.awaitingLogin(rejected, reason: .notSignedIn))
        #expect(opened.withLock { $0 }.isEmpty)
        #expect(controller.remoteSetup.openedSignInURL == nil)
        controller.applyTailnetNodeState(.awaitingLogin(accepted, reason: .notSignedIn))
        #expect(opened.withLock { $0 } == [accepted])
    }

    @Test("The tailnet state key is made once as 256 bits and read back on the next launch")
    func tailnetStateKeyIsMadeOnceAndReadBack() throws {
        let backend = StubIdentityKeychainBackend()
        let firstLaunch = HostTailnetStateKeyStore(backend: backend)
        let nextLaunch = HostTailnetStateKeyStore(backend: backend)

        let made = try firstLaunch.loadOrCreateKey()
        let readBack = try nextLaunch.loadOrCreateKey()

        #expect(made.bitCount == 256)
        #expect(readBack == made)
    }
}

@MainActor
func hasReplacedPairingOffer(_ previous: ActivePairingOffer, on controller: HostSessionController) -> Bool {
    guard let current = controller.activePairingOffer else {
        return false
    }
    return current.ticket.ticketID != previous.ticket.ticketID
}

@MainActor
func makeRemoteSetupHost(
    hostTailnet: HostTailnet?,
    tailnetSettings: HostTailnetSettings = makePrivateHostTailnetSettings(),
    peerStore: any PeerStore = InMemoryPeerStore(),
    clock: @escaping HostQuicServer.Clock = { Int64(Date().timeIntervalSince1970) },
    remoteSetupClock: any Clock<Duration> = ContinuousClock(),
    openURL: @escaping @MainActor (URL) -> Void = { _ in },
    cloudflareConfigStore: HostCloudflareConfigStore? = nil
) -> HostSessionController {
    HostSessionController(
        hostStaticKey: NoisePrivateKey(),
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: peerStore,
        accessibilityChecker: StubAccessibilityChecker(trusted: true),
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        lanAddressResolver: { "192.168.1.42" },
        hostTailnet: hostTailnet,
        tailnetSettings: tailnetSettings,
        cloudflareConfigStore: cloudflareConfigStore,
        clock: clock,
        remoteSetupClock: remoteSetupClock,
        openURL: openURL
    )
}
