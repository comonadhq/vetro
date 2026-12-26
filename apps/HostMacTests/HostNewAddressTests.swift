import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("New addresses for a phone in a Session", .serialized, .timeLimit(.minutes(1)))
struct HostNewAddressTests {
    @Test("The list has each address of now, and names what only has a pause [control:host-new-address-list]")
    func listNamesAddressesAndPauses() async throws {
        let lan = Mutex<String?>("192.168.1.42")
        let settings = try makeIsolatedHostTailnetSettings()
        let host = try makeHost(lan: { lan.withLock { $0 } }, tailnetSettings: settings)
        #expect(host.currentAddressList == nil)
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        let home = "lan://192.168.1.42:\(port)"
        let node = "ts://studio-vetro.tail1a2b3.ts.net"
        try expect(host, [home], [])

        settings.setHasStoredSignIn(true)
        try expect(host, [home], .tailscale)
        try host.applyTailnetAdvert(makeTailnetSelf())
        try expect(host, [home, node], [])
        #expect(try host.currentAddressList?.tailscaleNode == HostTailscaleNode(
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "owner@example.com"
        ))

        host.cloudflareState.namedHostname = "typed.example.com"
        host.cloudflareState.tunnelTokenDraft = "typed"
        try expect(host, [home, node], [])
        host.cloudflareState.ownsNamedTunnel = true
        host.cloudflareState.tunnelTokenDraft = ""
        try expect(host, [home, node], .tunnel)
        host.cloudflareState.activeRoute = .cloudflareQuickTunnel(hostname: "red-blue.trycloudflare.com")
        try expect(host, [home, node, "cfq://red-blue.trycloudflare.com"], .tunnel)
        host.cloudflareState.activeRoute = .cloudflareNamedTunnel(hostname: "mac.example.com")
        try expect(host, [home, node, "cf://mac.example.com"], [])

        for noNetwork in [nil, "169.254.10.20", "1.2.3.4"] {
            lan.withLock { $0 = noNetwork }
            try expect(host, [node, "cf://mac.example.com"], .localNetwork)
        }
        await host.stopHosting()
    }

    @Test("A saved tunnel stays in the list also after a hidden Keychain [control:host-new-address-tunnel]")
    func savedTunnelStaysKnown() async throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        let store = HostCloudflareConfigStore(backend: keychain.makeBackend())
        let tunnel = HostCloudflareNamedConfig(hostname: "mac.example.com")
        let mark = HostKeyMark.inMemory()
        _ = try HostIdentityStore(backend: keychain.makeBackend(), mark: mark).loadOrCreateStaticKey()
        try store.save(config: tunnel, tunnelToken: "token")
        let show = keychain.hideLogin()
        let host = try keychain.makeController(wish: .on, mark: mark)
        #expect(!host.cloudflareState.ownsNamedTunnel)

        show()
        try await host.startHosting(port: 0)
        #expect(host.currentAddressList?.pausedKinds.contains(.tunnel) == true)
        #expect(try visibleText(of: tunnelPage(of: host), expecting: ["Sign Out"]).contains("Sign Out"))
        await host.confirmCloudflareSignOut()
        #expect(host.currentAddressList?.pausedKinds.contains(.tunnel) == false)
        #expect(try visibleText(of: tunnelPage(of: host)).lacks("Sign Out"))
        await host.stopHosting()

        try store.save(config: tunnel, tunnelToken: "token")
        keychain.setLookupStatus(errSecInteractionNotAllowed, in: .login)
        #expect(try keychain.makeController(wish: .on, mark: mark).cloudflareState.ownsNamedTunnel)
    }

    @Test("After a sign-out that failed, Sign Out stays there [control:host-new-address-sign-out]", arguments: 0 ... 3)
    func failedSignOutCanRepeat(deletes: Int) async throws {
        let keychain = RecordingCFKeychainBackend()
        let store = HostCloudflareConfigStore(backend: keychain)
        try store.save(config: HostCloudflareNamedConfig(hostname: "mac.example.com"), tunnelToken: "token")
        let host = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: store,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .failure(.tunnelStartFailed))
        )
        keychain.setFailOnDelete(true, after: deletes)

        await host.confirmCloudflareSignOut()

        #expect(host.cloudflareState.canSignOut == (deletes < 3))
    }

    @Test("The address of a real network comes before a virtual one [control:host-new-address-network]")
    func realNetworkComesFirst() {
        let wifi = { InterfaceAddress(interfaceName: "en0", ipv4Address: $0, isLoopback: false) }
        let bridge = InterfaceAddress(interfaceName: "bridge100", ipv4Address: "192.168.64.1", isLoopback: false)
        for (address, wanted) in [
            ("192.168.1.42", "192.168.1.42"), ("1.2.3.4", "1.2.3.4"), ("169.254.10.20", "192.168.64.1")
        ] {
            #expect(HostNetworkAddressResolver.selectPreferredIPv4(from: [bridge, wifi(address)]) == wanted)
        }
    }

    @Test(
        "A phone gets each change one time, and an earlier phone gets nothing [control:host-new-address-send]"
    )
    func phoneGetsEachChange() async throws {
        let (hostKey, phoneKey, olderKey) = (NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey())
        let host = try makeHost(hostKey: hostKey, phones: [phoneKey.publicKey, olderKey.publicKey])
        host.addressCheckDelay = .milliseconds(20)
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        let home = "lan://192.168.1.42:\(port)"

        let older = try await connect(
            olderKey,
            to: hostKey,
            port: port,
            features: .v1Baseline.subtracting(.newAddresses)
        )
        #expect(try await lists(on: older, until: .pong(timestampMs: 42)).isEmpty)
        await older.close()
        try await waitUntilMain { host.activeSessionID == nil }

        let phone = try await connect(phoneKey, to: hostKey, port: port, features: .v1Baseline)
        #expect(try await nextList(on: phone)?.addresses == [home])
        try await Task.sleep(for: .milliseconds(100))
        host.cloudflareState.activeRoute = .cloudflareNamedTunnel(hostname: "mac.example.com")
        #expect(try await nextList(on: phone)?.addresses == [home, "cf://mac.example.com"])
        await phone.close()
        await host.stopHosting()
    }

    private func tunnelPage(of host: HostSessionController) -> some View {
        VStack(spacing: 8) { HostCloudflareSectionView(controller: host) }.frame(width: 640)
    }

    private func expect(_ host: HostSessionController, _ addresses: [String], _ paused: HostAddressKinds) throws {
        let list = try #require(host.currentAddressList)
        #expect(list.addresses == addresses)
        #expect(list.pausedKinds == paused)
    }

    private func nextList(on phone: ClientQuicTransport) async throws -> HostAddressList? {
        while true {
            let frame = try await phone.receiveFrame()
            if frame.channel == .control, case let .hostAddresses(list) = try ControlMessage.decode(frame.payload) {
                return list
            }
        }
    }

    private func lists(on phone: ClientQuicTransport, until last: ControlMessage) async throws -> [HostAddressList] {
        var lists: [HostAddressList] = []
        while true {
            let frame = try await phone.receiveFrame()
            guard frame.channel == .control else { continue }
            let message = try ControlMessage.decode(frame.payload)
            if case let .hostAddresses(list) = message { lists.append(list) }
            if message == last { return lists }
        }
    }

    private func connect(
        _ key: NoisePrivateKey,
        to hostKey: NoisePrivateKey,
        port: UInt16,
        features: ProtocolFeatureSet
    ) async throws -> ClientQuicTransport {
        let phone = ClientQuicTransport(clientStaticKey: key)
        _ = try await phone.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let hello = HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)
        for message in [ControlMessage.hello(hello), .ping(timestampMs: 42)] {
            try await phone.sendFrame(WireFrame(channel: .control, payload: message.encode()))
        }
        return phone
    }

    private func makeHost(
        hostKey: NoisePrivateKey = NoisePrivateKey(),
        phones: [NoisePublicKey] = [],
        lan: @escaping @Sendable () -> String? = { "192.168.1.42" },
        tailnetSettings: HostTailnetSettings? = nil
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: phones.enumerated().map { index, key in
                PairedPeer(id: "phone-\(index)", name: "iPhone \(index)", publicKey: key, pairedAtUnixSeconds: 1000)
            }),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            lanAddressResolver: lan,
            wakeMACResolver: { [] },
            tailnetSettings: tailnetSettings ?? makeIsolatedHostTailnetSettings()
        )
    }
}
