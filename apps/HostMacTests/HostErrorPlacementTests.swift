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
        let reason = "No reachable LAN or Tailscale address is available for pairing."

        let text = try await waitForVisibleText(reason, in: sheet)

        #expect(text.localizedCaseInsensitiveContains(reason))
        await controller.stopHosting()
    }

    @Test("A Start Hosting failure shows its reason in the Remote Access hosting card")
    func startHostingFailureShowsInTheHostingCard() async throws {
        let controller = try await makeHostAfterFailedStart()

        let text = try visibleText(
            of: RemoteAccessPane(controller: controller, isPairDevicePresented: .constant(false)),
            size: CGSize(width: 700, height: 360)
        )

        #expect(text.localizedCaseInsensitiveContains(HostErrorNotice.identityLoadFailure.message))
    }

    @Test("A Start Hosting failure shows its reason in the Pair Device sheet")
    func startHostingFailureShowsInThePairDeviceSheet() async throws {
        let controller = try await makeHostAfterFailedStart()

        let text = try visibleText(of: PairDeviceSheet(controller: controller))

        #expect(text.localizedCaseInsensitiveContains(HostErrorNotice.identityLoadFailure.message))
    }

    @Test("A Start Hosting listener failure shows its reason in the Remote Access hosting card")
    func startHostingListenerFailureShowsInTheHostingCard() async throws {
        let portHolder = makeRemoteSetupHost(hostTailnet: nil)
        try await portHolder.startHosting(port: 0)
        let takenPort = try #require(portHolder.listeningPort)
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await #expect(throws: NetworkAdapterError.self) {
            try await controller.startHosting(port: takenPort)
        }

        let reason = try #require(controller.errorMessage(in: .hosting))
        let text = try visibleText(
            of: RemoteAccessPane(controller: controller, isPairDevicePresented: .constant(false)),
            size: CGSize(width: 700, height: 360)
        )

        let lead = "Vetro could not start hosting: listenerFailed("
        #expect(reason.hasPrefix(lead))
        #expect(text.localizedCaseInsensitiveContains(lead))
        await portHolder.stopHosting()
    }

    @Test("A Start Named Tunnel with an invalid Access Team Domain shows its reason in the Cloudflare group")
    func invalidTeamDomainShowsInTheCloudflareGroup() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        controller.cloudflareState.accessTeamDomain = "my team.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "vetro-aud"
        await #expect(throws: NetworkAdapterError.cloudflareJWKSUnavailable("invalid Cloudflare Access team domain")) {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: "cf-token",
                loopbackPort: 0
            )
        }

        let reason = "Cloudflare Access Team Domain must be a valid domain, such as team.cloudflareaccess.com."

        let text = try visibleText(of: VStack(spacing: 8) {
            HostCloudflareSectionView(controller: controller)
        }.frame(width: 640))

        #expect(text.localizedCaseInsensitiveContains(reason))
        await controller.stopHosting()
    }

    @Test("A tunnel failure shows its reason in the Cloudflare group")
    func tunnelFailureShowsInTheCloudflareGroup() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        controller.cloudflareState.accessTeamDomain = "team.example.com"
        let reason = "Both Cloudflare Access Team Domain and Audience (AUD) are required."
        await #expect(throws: NetworkAdapterError.connectionFailed(reason)) {
            try await controller.startCloudflareNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: "cf-token",
                loopbackPort: 0
            )
        }

        let text = try visibleText(of: VStack(spacing: 8) {
            HostCloudflareSectionView(controller: controller)
        }.frame(width: 640))

        #expect(text.localizedCaseInsensitiveContains(reason))
        await controller.stopHosting()
    }

    private func makeHostAfterFailedStart() async throws -> HostSessionController {
        let backend = StubIdentityKeychainBackend()
        backend.setFailError(.peerPersistenceFailed("keychain locked"))
        let controller = try HostSessionController(
            identityStore: HostIdentityStore(backend: backend),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        await controller.performRemoteSetupAction(.startHosting)
        return controller
    }
}
