import AppKit
import CoreProtocol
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
        try await waitUntilMain { controller.activeSessionID == nil }
        let text = try await waitForVisibleText("Owner iPhone Is Paired", "Pair Another Device", in: sheet)
        #expect(text.contains("Owner iPhone Is Paired"))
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
        try await waitUntilMain { controller.activePairingOffer == nil }
        #expect(!controller.hasPairedNewDevice)
        await client.close()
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
        controller.dismissPairingOffer()
        controller.activeSessionID = UUID()
        #expect(controller.busyPairingLine?.hasPrefix("A device controls this Mac.") == true)
        controller.activePeerName = "Owner iPhone"
        let line = "Owner iPhone controls this Mac."
        #expect(try await waitForVisibleText(line, in: sheet).contains(line))

        controller.hasPairedNewDevice = true
        let paired = try await waitForVisibleText("Try it from your phone", in: sheet)
        #expect(paired.contains("Try it from your phone"))
        #expect(paired.lacks("Pair Another Device"))
    }

    @Test("From its first use, a code is hidden and stays until the pairing ends [control:host-pair-used-code]")
    func usedCodeIsHiddenUntilThePairingEnds() async throws {
        let seconds = Mutex<Int64>(1_800_000_000)
        let controller = makeRemoteSetupHost(hostTailnet: nil, clock: { seconds.withLock { $0 } })
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer != nil }
        let used = try #require(controller.activePairingOffer)
        #expect(try await waitForVisibleText("No camera?", in: sheet).contains("No camera?"))

        await controller.handleSessionEvent(.pairingStarted(offerID: used.ticket.offerID))
        let line = "Your phone is pairing"
        let text = try await waitForVisibleText(line, in: sheet)
        #expect(text.contains(line))
        #expect(text.lacks("No camera?"))
        seconds.withLock { $0 += 600 }
        await controller.renewStaleQRCodeOffer()
        #expect(controller.activePairingOffer?.ticket == used.ticket)

        await controller.handleSessionEvent(.pairingFailed(offerID: used.ticket.offerID))
        try await waitUntilMain { hasReplacedPairingOffer(used, on: controller) }
        #expect(controller.activePairingOffer?.isUsed == false)
    }

    @Test("A pairing that ends while the code changes still ends the codes [control:host-pair-late-success]")
    func lateSuccessEndsTheCodes() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        await controller.beginSharingSetupWork(.pairing)
        let gate = PairingInvalidationHoldGate()
        defer { gate.release() }
        controller.pendingPairingInvalidationTask = Task { await gate.wait() }
        let before = controller.pairingOfferEpoch
        let codes = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { controller.pairingOfferEpoch != before }

        await controller.handleSessionEvent(.connected(Self.newSession()))
        gate.release()
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.hasPairedNewDevice)
        #expect(controller.activePairingOffer == nil)
        codes.cancel()
        try await codes.value
    }

    @Test("After the first pairing, the status line asks for no scan [control:host-pair-status]")
    func firstPairingUpdatesTheStatusLine() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        await controller.beginSharingSetupWork(.pairing)
        defer { Task { await controller.shutdownForTermination() } }
        let offer = try await controller.beginPairing(mode: .qrCode)
        let line = { controller.connectStatus(needsLoginItemApproval: false).line }
        #expect(line() == "A phone cannot connect yet. Scan the code in Pair Device.")
        #expect(!controller.sharing.setup.isOpen)

        try await pair(NoisePrivateKey(), with: offer, on: controller)
        try await waitUntilMain { controller.hasPairedNewDevice && controller.activeSessionID == nil }
        try await waitUntilMain { line() == "A phone can connect on this network." }
    }

    @Test("A refused pairing gets a new code one time [control:host-pair-refused-code]")
    func refusedPairingGetsANewCode() async throws {
        let peers = InMemoryPeerStore()
        let controller = makeRemoteSetupHost(hostTailnet: nil, peerStore: peers)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (_, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer != nil }
        let used = try #require(controller.activePairingOffer)
        await peers.setInjectedSaveError(.peerPersistenceFailed("full"))
        await #expect(throws: NetworkAdapterError.self) {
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
        "The sheet names a missing permission, and its button asks macOS first [control:host-pair-permission-ask]",
        arguments: [
            PermissionCase(
                line: "macOS asks you first",
                button: "Allow Screen Recording",
                permission: .screenRecording,
                steps: [.asked(.screenRecording)]
            ),
            PermissionCase(
                line: "in the Accessibility list",
                button: "Open System Settings",
                permission: .accessibility,
                steps: [.asked(.accessibility), .opened("Privacy_Accessibility")]
            ),
            PermissionCase(
                line: "add Vetro for Mac",
                button: "Open System Settings",
                permission: .accessibility,
                steps: [.asked(.accessibility), .opened("Privacy_Accessibility")],
                asksPerApp: true
            )
        ]
    )
    func sheetNamesTheMissingPermission(missing: PermissionCase) async throws {
        let asked = PermissionRecorder(
            hasScreen: missing.permission == .accessibility,
            asksPerApp: missing.asksPerApp
        )
        let controller = makeRemoteSetupHost(
            hostTailnet: nil,
            openURL: { asked.record(.opened($0.query() ?? "")) },
            accessibilityChecker: asked,
            screenRecordingChecker: asked
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        let text = try await waitForVisibleText(missing.line, missing.button, in: sheet)
        #expect(text.contains(missing.line))
        #expect(text.contains(missing.button))
        #expect(controller.missingPermission?.step == controller.permissionStep(missing.permission))
        #expect(asked.steps.isEmpty)

        controller.openSystemSettings(for: missing.permission)
        #expect(asked.steps == missing.steps)
    }

    @Test("The page that asked for the screen comes back one time after the restart [control:host-pair-return]")
    func pageComesBackAfterTheRestart() async throws {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let controller = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            screenRecordingChecker: StubScreenRecordingChecker(granted: false)
        )
        func route(hasScreen: Bool = true) -> HostSettingsRoute? {
            HostAppBootstrap.takeRouteAtLaunch(from: settings, hasScreen: hasScreen)
        }
        #expect(route() == nil)
        controller.openSystemSettings(for: .accessibility)
        #expect(route() == nil)
        controller.openSystemSettings(for: .screenRecording)
        #expect(route() == HostSettingsRoute(.screenRecording))
        #expect(route() == nil)
        controller.openSystemSettings(for: .screenRecording)
        #expect(route(hasScreen: false) == nil)

        await controller.beginSharingSetupWork(.pairing)
        controller.openSystemSettings(for: .screenRecording)
        #expect(route(hasScreen: false) == .pairDevice)
        #expect(route() == nil)

        controller.openSystemSettings(for: .screenRecording)
        await controller.pairDeviceDidClose()
        #expect(route() == .pairDevice)

        await controller.beginSharingSetupWork(.pairing)
        controller.openSystemSettings(for: .screenRecording)
        controller.pairedPeers = [PairedPeer(
            id: "phone",
            name: "Alex iPhone",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 100
        )]
        await controller.pairDeviceDidClose()
        #expect(route() == nil)

        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        settings.setReturnPlace(.pairDevice)
        await controller.handleSessionEvent(.connected(Self.newSession()))
        #expect(route() == nil)
    }

    @Test("The open sheet lets macOS quit and restart the app [control:host-pair-quit]")
    func openSheetLetsTheAppQuit() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HostSettingsView(
            controller: controller,
            lifecycleStore: makeTestLifecycleStore(),
            route: .constant(.pairDevice)
        ))
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await waitUntilMain { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        defer { window.endSheet(sheet) }
        try await waitUntilMain { !sheet.preventsApplicationTerminationWhenModal }
    }

    @Test("The wish to come back is in the saved settings")
    func wishToComeBackIsSaved() throws {
        try withPrivateTestDefaults(prefix: "pair-device") { defaults in
            HostSharingSettings(defaults: defaults).setReturnPlace(.pairDevice)
            #expect(HostSharingSettings(defaults: defaults).returnPlace == .pairDevice)
            HostSharingSettings(defaults: defaults).setReturnPlace(nil)
            #expect(HostSharingSettings(defaults: defaults).returnPlace == nil)
        }
    }

    private static func newSession(wasNewlyPaired: Bool = true) -> AuthenticatedPeerSession {
        AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "phone",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "482913",
            wasNewlyPaired: wasNewlyPaired,
            sessionState: SessionStateMachine()
        )
    }

    private func show(_ controller: HostSessionController) -> (NSView, NSWindow) {
        let sheet = NSHostingView(rootView: PairDeviceSheet(controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: PairDeviceSheet.width, height: 640),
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

extension HostPairDeviceSheetTests {
    @Test("A Mac with both permissions shows no line [control:host-pair-permission]")
    func completeMacShowsNoLine() async {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await controller.recheckPermissions()
        #expect(controller.missingPermission == nil)
    }

    @Test("In a Session no code exists, and End Session brings the next one [control:host-pair-no-code-in-session]")
    func openSessionHasNoCode() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        try await waitUntilMain { controller.activePairingOffer != nil }
        let first = try #require(controller.activePairingOffer)
        let owner = ClientQuicTransport()
        defer { Task { await owner.close() } }
        try await pair(owner, with: first, on: controller)
        try await waitUntilMain { controller.activeSessionID != nil }

        controller.pairAnotherDevice()
        let text = try await waitForVisibleText("End Session", "controls this Mac.", in: sheet)
        #expect(text.contains("End Session"))
        #expect(text.contains("controls this Mac."))
        #expect(text.lacks("No camera?") && text.lacks("Point the camera"))
        for mode in [PairingChannelMode.qrCode, .manualDetails] {
            await #expect(throws: NetworkAdapterError.hostBusy) { try await controller.beginPairing(mode: mode) }
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.activePairingOffer == nil)

        await controller.endSessionToPair()
        try await waitUntilMain { controller.activeSessionID == nil && controller.activePairingOffer != nil }
        #expect(controller.activePairingOffer?.ticket != first.ticket)
    }

    @Test("A Session that starts ends the code on the screen [control:host-pair-session-ends-code]")
    func startedSessionEndsTheCode() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        for isReady in [true, false] {
            let gate = PairingInvalidationHoldGate()
            defer { gate.release() }
            if !isReady {
                controller.pendingPairingInvalidationTask = Task { await gate.wait() }
            }
            let epoch = controller.pairingOfferEpoch
            let codes = Task { try await controller.keepPairingOfferFresh() }
            try await waitUntilMain {
                isReady ? controller.activePairingOffer != nil : controller.pairingOfferEpoch != epoch
            }
            let shown = controller.activePairingOffer

            await controller.handleSessionEvent(.connected(Self.newSession(wasNewlyPaired: false)))
            gate.release()
            try await codes.value
            #expect(controller.activePairingOffer == nil)
            if let shown {
                await #expect(throws: NetworkAdapterError.pairingNotActive) {
                    _ = try await controller.pairingRegistry.consume(
                        ticketID: shown.ticket.ticketID,
                        nowUnixSeconds: shown.ticket.expiresAtUnixSeconds - 1
                    )
                }
            }
            #expect(!controller.hasPairedNewDevice)
            controller.clearActiveSessionState()
        }
    }

    @Test("In the first Session, the sheet has a text field for the practice [control:host-pair-practice]")
    func pairedSheetHasAPracticeField() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let (sheet, window) = show(controller)
        defer { window.orderOut(nil) }
        controller.activePairingOffer = nil
        controller.hasPairedNewDevice = true
        #expect(Self.textView(in: sheet) == nil)
        controller.activeSessionID = UUID()
        let line = PairingPracticeField.firstLine
        #expect(try await waitForVisibleText(line, in: sheet).contains(line))
        let field = try #require(Self.textView(in: sheet))
        #expect(field.isEditable)
        #expect(field.string.hasPrefix(line))
        #expect(field.enclosingScrollView?.documentView?.frame.height ?? 0 > sheet.frame.height)
    }

    private static func textView(in view: NSView) -> NSTextView? {
        view as? NSTextView ?? view.subviews.lazy.compactMap(textView).first
    }
}

enum PermissionStep: Equatable, Sendable {
    case asked(HostPermission)
    case opened(String)
}

struct PermissionCase: Sendable {
    let line: String
    let button: String
    let permission: HostPermission
    let steps: [PermissionStep]
    var asksPerApp = false
}

final class PermissionRecorder: AccessibilityPermissionChecking, ScreenRecordingPermissionChecking {
    let asksPerApp: Bool
    private let hasScreen: Bool
    private let recorded = Mutex<[PermissionStep]>([])

    init(hasScreen: Bool, asksPerApp: Bool) {
        self.hasScreen = hasScreen
        self.asksPerApp = asksPerApp
    }

    var steps: [PermissionStep] {
        recorded.withLock { $0 }
    }

    func record(_ step: PermissionStep) {
        recorded.withLock { $0.append(step) }
    }

    func isAccessibilityTrusted() -> Bool {
        false
    }

    func isScreenRecordingGranted() -> Bool {
        hasScreen
    }

    func requestAccessibility() {
        record(.asked(.accessibility))
    }

    func requestScreenRecording() {
        record(.asked(.screenRecording))
    }
}
