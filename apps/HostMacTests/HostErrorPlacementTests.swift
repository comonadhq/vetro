import AppKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host errors next to their controls")
@MainActor
struct HostErrorPlacementTests {
    @Test("A pairing failure shows its reason in the Pair Device sheet")
    func pairingFailureShowsInThePairDeviceSheet() async throws {
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let sheet = NSHostingView(rootView: PairDeviceSheet(controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let reason = "This Mac has no network that a phone can reach. Connect it to Wi-Fi."

        let text = try await waitForVisibleText([reason], in: sheet)

        #expect(text.contains(reason))
        await controller.stopHosting()
    }

    @Test("A Start Hosting listener failure sets its reason as the hosting error")
    func startHostingListenerFailureSetsTheHostingError() async throws {
        let portHolder = makeRemoteSetupHost(hostTailnet: nil)
        try await portHolder.startHosting(port: 0)
        let takenPort = try #require(portHolder.listeningPort)
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.startHosting(port: takenPort)
        }

        let reason = try #require(controller.errorMessage(in: .hosting))
        #expect(reason == "Vetro couldn’t start sharing. Wait 10 seconds, and Vetro tries again.")
        await portHolder.stopHosting()
    }

    @Test("A Start Named Tunnel with an invalid Access Team Domain sets its reason as the tunnel error")
    func invalidTeamDomainSetsTheTunnelError() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        controller.cloudflareState.accessTeamDomain = "my team.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "vetro-aud"
        await #expect(throws: NetworkAdapterError.cloudflareJWKSUnavailable("invalid Cloudflare Access team domain")) {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: sampleTunnelToken("cf"),
                loopbackPort: 0
            )
        }

        let reason = "This Team Domain isn’t correct. Use a domain such as team.cloudflareaccess.com."
        #expect(controller.errorMessage(in: .tunnel) == reason)
        await controller.stopHosting()
    }

    @Test("A wrong tunnel address asks for a correct address [control:host-tunnel-address]")
    func wrongTunnelAddressAsksForACorrectOne() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com:443",
                tunnelToken: sampleTunnelToken("cf"),
                loopbackPort: 0
            )
        }
        #expect(controller.errorMessage(in: .tunnel)
            == "This address isn’t correct. Use an address such as mac.example.com.")
        await controller.stopHosting()
    }

    @Test("A wrong Tunnel Token starts nothing and asks for a new copy [control:host-tunnel-token]", arguments: [
        "cloudflared service install eyJhIjoiYSJ9", "bm90IGpzb24=", String(sampleTunnelToken("cf").dropLast(8))
    ])
    func wrongTunnelTokenAsksForANewCopy(token: String) async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        let savedToken = controller.cloudflareState.tunnelTokenDraft
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: token,
                loopbackPort: 0
            )
        }
        #expect(controller.errorMessage(in: .tunnel)
            == "This Tunnel Token isn’t correct. Copy it again from Cloudflare.")
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.cloudflareState.tunnelTokenDraft == savedToken)
        await controller.stopHosting()
    }

    @Test("The command that Cloudflare shows holds a good Tunnel Token [control:host-tunnel-command]", arguments: [
        "cloudflared service install TOKEN", "cloudflared tunnel run --token=TOKEN\n", " TOKEN "
    ])
    func commandHoldsAGoodTunnelToken(text: String) async throws {
        let token = sampleTunnelToken("cf")
        let wrapped = token.prefix(20) + "\n" + token.dropFirst(20)
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: text.replacing("TOKEN", with: wrapped),
            loopbackPort: 0
        )
        #expect(controller.cloudflareState.tunnelTokenDraft == token)
        #expect(controller.errorMessage(in: .tunnel) == nil)
        await controller.stopHosting()
    }

    @Test("A tunnel with a token that stops names the token [control:host-tunnel-stop]", arguments: [true, false])
    func stoppedTunnelNamesItsToken(hasToken: Bool) async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        if hasToken {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: sampleTunnelToken("old"),
                loopbackPort: 0
            )
        }
        await controller.handleCloudflaredUnexpectedExit(epoch: nil, status: 1)
        #expect(controller.errorMessage(in: .tunnel) == (hasToken
                ? "The Cloudflare tunnel stopped. Check the Tunnel Token, then start it again."
                : "The Cloudflare tunnel stopped. Start it again."))
        await controller.stopHosting()
    }
}
