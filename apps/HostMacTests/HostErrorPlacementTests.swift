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
        let controller = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil }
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

        #expect(text.contains(reason))
        await controller.stopHosting()
    }
}
