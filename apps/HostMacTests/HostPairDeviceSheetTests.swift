import AppKit
import CryptoNoise
import InputEngine
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@Suite("Pair Device sheet of the Mac")
@MainActor
struct HostPairDeviceSheetTests {
    @Test("A new device gets no next code, and Pair Another Device makes one [control:host-pair-no-new-code]")
    func newDeviceGetsNoNextCode() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer?.mode == .qrCode }
        let first = try #require(controller.activePairingOffer)

        let phone = NoisePrivateKey()
        try await pair(phone, with: first, on: controller)
        try await waitUntilMain { controller.hasPairedNewDevice }
        let text = try await waitForVisibleText("Your Device Is Paired", "Pair Another Device", in: sheet)
        #expect(text.contains("Your Device Is Paired"))
        #expect(text.contains("Pair Another Device"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.activePairingOffer == nil)

        controller.pairAnotherDevice()
        try await waitUntilMain { controller.activePairingOffer != nil }
        let next = try #require(controller.activePairingOffer)
        #expect(!controller.hasPairedNewDevice)
        let client = ClientQuicTransport(clientStaticKey: phone)
        defer { Task { await client.close() } }
        _ = try await client.connect(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: #require(controller.hostPublicKey)
        )
        try await waitUntilMain { hasReplacedPairingOffer(next, on: controller) }
        #expect(!controller.hasPairedNewDevice)
    }

    @Test("The sheet names the device that controls the Mac before the next scan [control:host-pair-busy-line]")
    func sheetNamesTheControllingDevice() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer != nil }
        #expect(controller.busyPairingLine == nil)
        controller.activePeerName = "Owner iPhone"
        let line = "Owner iPhone controls this Mac."
        #expect(try await waitForVisibleText(line, in: sheet).contains(line))

        controller.activePairingOffer = nil
        controller.hasPairedNewDevice = true
        let paired = try await waitForVisibleText(line, "Pair Another Device", in: sheet)
        #expect(paired.contains(line))
        #expect(paired.contains("Pair Another Device"))
    }

    @Test("A refused pairing gets a new code one time [control:host-pair-refused-code]")
    func refusedPairingGetsANewCode() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (_, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer != nil }
        let first = try #require(controller.activePairingOffer)
        let owner = ClientQuicTransport()
        defer { Task { await owner.close() } }
        try await pair(owner, with: first, on: controller)
        try await waitUntilMain { controller.activePeerName == "Owner iPhone" }

        controller.pairAnotherDevice()
        try await waitUntilMain { controller.activePairingOffer != nil }
        let used = try #require(controller.activePairingOffer)
        await #expect(throws: NetworkAdapterError.hostBusy) {
            try await pair(NoisePrivateKey(), with: used, on: controller)
        }
        try await waitUntilMain { hasReplacedPairingOffer(used, on: controller) }
        let next = try #require(controller.activePairingOffer)

        await #expect(throws: NetworkAdapterError.pairingTokenReplayed) {
            try await pair(NoisePrivateKey(), with: used, on: controller)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.activePairingOffer == next)
    }

    @Test(
        "The sheet names a missing permission, and its button asks macOS [control:host-pair-permission-ask]",
        arguments: [
            PermissionCase(line: "Allow Screen Recording", hasScreen: false, asks: [.screen]),
            PermissionCase(line: "Allow Accessibility", hasScreen: true, asks: [.control])
        ]
    )
    func sheetNamesTheMissingPermission(permission: PermissionCase) async throws {
        let asked = PermissionRecorder(hasScreen: permission.hasScreen)
        let controller = makeRemoteSetupHost(
            hostTailnet: nil,
            accessibilityChecker: asked,
            screenRecordingChecker: asked
        )
        await controller.recheckPermissions()
        let text = try visibleText(
            of: MissingPermissionCard(controller: controller),
            size: CGSize(width: 420, height: 90),
            expecting: [permission.line, "Open System Settings"]
        )
        #expect(text.contains(permission.line))
        #expect(text.contains("Open System Settings"))
        #expect(asked.requests.isEmpty)

        try controller.requestPermission(for: #require(controller.missingPermission?.step))
        #expect(asked.requests == permission.asks)
    }

    @Test("A Mac with both permissions shows no line [control:host-pair-permission]")
    func completeMacShowsNoLine() async {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await controller.recheckPermissions()
        #expect(controller.missingPermission == nil)
    }

    private func show(_ controller: HostSessionController) -> (NSView, NSWindow) {
        let sheet = NSHostingView(rootView: PairDeviceSheet(controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        window.orderFront(nil)
        return (sheet, window)
    }

    private func pair(
        _ phone: NoisePrivateKey,
        with offer: ActivePairingOffer,
        on controller: HostSessionController
    ) async throws {
        let client = ClientQuicTransport(clientStaticKey: phone)
        defer { Task { await client.close() } }
        try await pair(client, with: offer, on: controller)
    }

    private func pair(
        _ client: ClientQuicTransport,
        with offer: ActivePairingOffer,
        on controller: HostSessionController
    ) async throws {
        _ = try await client.pair(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: #require(controller.hostPublicKey),
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Owner iPhone"
        )
    }
}

enum AskedPermission: Equatable, Sendable {
    case screen
    case control
}

struct PermissionCase: Sendable {
    let line: String
    let hasScreen: Bool
    let asks: [AskedPermission]
}

private final class PermissionRecorder: AccessibilityPermissionChecking, ScreenRecordingPermissionChecking {
    private let hasScreen: Bool
    private let asked = Mutex<[AskedPermission]>([])

    init(hasScreen: Bool) {
        self.hasScreen = hasScreen
    }

    var requests: [AskedPermission] {
        asked.withLock { $0 }
    }

    func isAccessibilityTrusted() -> Bool {
        false
    }

    func isScreenRecordingGranted() -> Bool {
        hasScreen
    }

    func requestAccessibility() {
        asked.withLock { $0.append(.control) }
    }

    func requestScreenRecording() {
        asked.withLock { $0.append(.screen) }
    }
}
