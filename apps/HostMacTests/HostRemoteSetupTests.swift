import CryptoNoise
import Foundation
import InputEngine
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
                    line: "Vetro cannot read its Tailscale sign-in. Sign in again.",
                    action: .signInAgain,
                    showsProgress: false
                )
            ),
            (
                .failed(.library(code: 7)),
                RemoteSetupStep(line: "Tailscale stopped on this Mac. Try again.", action: .retry, showsProgress: false)
            )
        ]

        for (state, expected) in cases {
            let step = remoteSetupStep(for: state, openedSignInURL: signInURL, hasStoredSignIn: false, isHosting: false)
            #expect(step == expected, "step for \(state)")
        }
    }

    @Test("A row that cannot work names the step that helps now [control:host-remote-next-step]")
    func rowNamesTheStepThatHelps() throws {
        let signIn = "Sign in to your Tailscale account first."
        let steps: [(TailnetNodeState, String?)] = try [
            (.running(makeTailnetSelf()), nil),
            (.stopped, signIn),
            (.starting, "Vetro contacts Tailscale. Wait a moment."),
            (.awaitingApproval, "Approve this Mac in the admin console first."),
            (.failed(.controlUnreachable), "Tailscale does not work now. Click Retry first."),
            (.failed(.library(code: 7)), "Tailscale does not work now. Click Retry first."),
            (.signedOut(.keyExpired), "Renew the Tailscale sign-in first."),
            (.failed(.stateUnreadable), signIn),
            (.signedOut(.notSignedIn), signIn)
        ]
        for (state, expected) in steps {
            #expect(remoteSetupNextStep(for: state, hasStoredSignIn: true, isHosting: true) == expected, "\(state)")
        }
        #expect(remoteSetupNextStep(for: .stopped, hasStoredSignIn: false, isHosting: false) == signIn)
        #expect(remoteSetupNextStep(for: .stopped, hasStoredSignIn: true, isHosting: false)
            == "Wait until a phone can connect.")

        let withoutTailscale = makeRemoteSetupHost(hostTailnet: nil)
        withoutTailscale.sharing.isManaged = true
        #expect(withoutTailscale.remoteSetupNextStep == "Start sharing first.")
        withoutTailscale.sharing.wish = .on
        #expect(withoutTailscale.remoteSetupNextStep == "Quit Vetro, then open it again.")
    }

    @Test("After Stop Sharing, no row asks a signed-in person to sign in [control:host-signed-in-rows]")
    func signedInPersonIsNotAskedToSignIn() throws {
        let controller = try makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        controller.sharing.isManaged = true
        controller.applyTailnetNodeState(.stopped)

        let text = try visibleText(
            of: RemoteAccessPane(controller: controller),
            size: CGSize(width: 700, height: 1100),
            expecting: ["Sharing is off."]
        )

        #expect(text.contains("Sharing is off."))
        #expect(text.lacks("Sign In to"), "\(text)")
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
            RemoteSetupRow(title: "Tailscale Address", value: "100.64.0.1"),
            RemoteSetupRow(title: "Sign-in expires", value: expiryText),
            RemoteSetupRow(title: "Home relay", value: "lhr")
        ])
    }

    @Test("The node name and the path of a paired Client come from the peer status [control:host-device-names]")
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
        #expect(rows.map(\.detail) == [
            "iphone-17-pro-vetro · Straight to this Mac, the fastest path",
            "Tailscale does not see this device",
            nil
        ])
        #expect(rows.map { $0.line(isConnected: false, dateFormat: Self.pairingDay) }
            == ["Ready with Tailscale", "Paired 1 January 1970", "Paired 1 January 1970"])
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

        let renewal = Task.immediate { @MainActor in try await controller.keepPairingOfferFresh() }
        #expect(controller.activePairingOffer == manual)
        renewal.cancel()
        try await renewal.value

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

    @Test("The line of a device says if it works and has no word of a path [control:host-device-line]", arguments: [
        (.direct, "Ready with Tailscale"),
        (.peerRelay, "Ready with Tailscale"),
        (.relay, "Ready with Tailscale"),
        (.idle, "Ready with Tailscale"),
        (.offline, "Paired 3 December 2026"),
        (nil, "Paired 3 December 2026")
    ] as [(TailnetPeerPath?, String)])
    func deviceLine(path: TailnetPeerPath?, line: String) {
        let row = Self.pairedRow("iPhone 17 Pro", path: path)
        let lines = [false, true].map { row.line(isConnected: $0, dateFormat: Self.pairingDay) }
        #expect(lines == [line, "Connected now"])
        for word in ["Direct", "Relay", "Idle", "Offline"] {
            #expect(!lines.contains { $0.localizedCaseInsensitiveContains(word) }, "\(word)")
        }
    }

    @Test("The symbol of a device comes from its name [control:host-device-symbol]", arguments: [
        ("iPad Air", "ipad"), ("ipad", "ipad"), ("Office iPhone", "iphone"), ("Desk", "iphone")
    ])
    func deviceSymbol(name: String, symbol: String) {
        #expect(Self.pairedRow(name, path: nil).symbol == symbol)
    }

    static let pairingDay = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: .gmt)
        .day().month(.wide).year()

    private static func pairedRow(_ name: String, path: TailnetPeerPath?) -> RemoteSetupPairedClientRow {
        RemoteSetupPairedClientRow(
            id: "a",
            deviceName: name,
            nodeName: nil,
            path: path,
            pairedAt: Date(timeIntervalSince1970: 1_796_256_000)
        )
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
    sharingSettings: HostSharingSettings = .inMemory(),
    peerStore: any PeerStore = InMemoryPeerStore(),
    clock: @escaping HostQuicServer.Clock = { Int64(Date().timeIntervalSince1970) },
    remoteSetupClock: any Clock<Duration> = ContinuousClock(),
    openURL: @escaping @MainActor (URL) -> Void = { _ in },
    cloudflareConfigStore: HostCloudflareConfigStore? = nil,
    accessibilityChecker: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true),
    screenRecordingChecker: any ScreenRecordingPermissionChecking = StubScreenRecordingChecker(granted: true),
    agentHookServices: HostAgentHookServices = .temporary(),
    lanAddressResolver: @escaping @Sendable () -> String? = { "192.168.1.42" }
) -> HostSessionController {
    HostSessionController(
        hostStaticKey: NoisePrivateKey(),
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: peerStore,
        accessibilityChecker: accessibilityChecker,
        screenRecordingChecker: screenRecordingChecker,
        lanAddressResolver: lanAddressResolver,
        hostTailnet: hostTailnet,
        tailnetSettings: tailnetSettings,
        sharingSettings: sharingSettings,
        cloudflareConfigStore: cloudflareConfigStore,
        clock: clock,
        remoteSetupClock: remoteSetupClock,
        agentHookServices: agentHookServices,
        openURL: openURL
    )
}
