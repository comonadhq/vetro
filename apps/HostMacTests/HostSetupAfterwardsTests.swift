import AppKit
import Foundation
import NetworkAdapters
import Observation
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@Suite("Places that Pair Device and the setup share", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostSetupAfterwardsTests {
    @Test("After the setup, a switch that waits for a restart says so [control:host-setup-later-restart]")
    func laterStillFindsTheRestart() async {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: .inMemory(wish: .on),
            screenRecordingChecker: StubScreenRecordingChecker(granted: false)
        )
        host.sharing.devices = .loaded(count: 1)
        host.sharing.setup.services.readScreenAccessInANewStart = { true }
        await host.recheckPermissions()
        #expect(host.setupPage == nil)
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(host.missingPermission?.step != .restartVetro)

        host.sharing.screen = .switchOff(.asked)
        await host.lookAtPermissions(alsoInANewStart: true)

        #expect(host.sharing.screen == .switchOff(.allowedAfterRestart))
        #expect(host.missingPermission?.step == .restartVetro)
    }

    @Test("The menu checks a switch that is on, and a picture of another day [control:host-screen-menu]")
    func menuChecksWhatIsNotProvenToday() async {
        let looks = Mutex(0)
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        let today = ScreenProof.sample.takenAt
        host.sharing.screenServices = HostScreenServices(check: ScreenAccessCheck {
            looks.withLock { $0 += 1 }
            return .worked
        }, now: { today })
        await host.recheckPermissions()
        host.sharing.setup.isOpen = true
        await host.checkScreenFromTheMenu()
        #expect(looks.withLock { $0 } == 0)

        host.sharing.setup.isOpen = false
        await host.checkScreenFromTheMenu()
        #expect(looks.withLock { $0 } == 1)
        #expect(host.sharing.screen.proof?.takenAt == today)
        await host.checkScreenFromTheMenu()
        #expect(looks.withLock { $0 } == 1)

        host.sharing.screenServices.now = { today.addingTimeInterval(172_800) }
        await host.checkScreenFromTheMenu()
        #expect(looks.withLock { $0 } == 2)

        for access in [HostScreenAccess.refused, .asking(wasRefused: true), .switchOff(.asked)] {
            host.sharing.screen = access
            await host.checkScreenFromTheMenu()
        }
        #expect(looks.withLock { $0 } == 2)
    }

    @Test("A closed setup window keeps the code of Pair Device [control:host-setup-other-code]")
    func closedSetupKeepsTheCodeOfPairDevice() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        host.sharing.setup.isOpen = true
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        host.sharing.devices = .loaded(count: 1)
        let shown = try await host.beginPairing(mode: .qrCode)

        await host.setupWindowDidClose()

        #expect(host.activePairingOffer?.ticket.offerID == shown.ticket.offerID)
    }

    @Test("A code comes by itself when the network comes back [control:host-pair-network-back]")
    func codeComesWithTheNetwork() async throws {
        let address = Mutex<String?>(nil)
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: .inMemory(wish: .on),
            lanAddressResolver: { address.withLock { $0 } }
        )
        host.sharing.setup.isOpen = true
        host.sharing.hasNetwork = false
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        host.sharing.devices = .loaded(count: 0)
        let window = shownWindow(SetupScanPage(controller: host))
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(host.activePairingOffer == nil)

        address.withLock { $0 = "192.168.1.42" }
        host.sharing.hasNetwork = true

        try await waitUntilMain { host.activePairingOffer != nil }
    }

    @Test("The way at home is ready only with a listener and a network [control:host-setup-home-ready]")
    func homeNeedsAListenerAndANetwork() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        #expect(!host.isHomeWayReady)
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        #expect(host.isHomeWayReady)

        host.sharing.hasNetwork = false
        #expect(!host.isHomeWayReady)
        host.sharing.hasNetwork = true
        host.sharing.localNetwork = .refused
        #expect(!host.isHomeWayReady)
        host.sharing.localNetwork = .registered
        #expect(host.isHomeWayReady)
    }

    @Test("The page of the code says why this Mac does not listen [control:host-setup-no-listener]")
    func codePageNamesTheFailure() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        host.sharing.devices = .loaded(count: 0)
        host.lastError = HostErrorNotice(area: .hosting, message: "Another app uses the port of Vetro.")
        let failed = try visibleText(
            of: SetupScanPage(controller: host),
            size: HostSetupView.size,
            expecting: ["Another app uses the port of Vetro."]
        )
        #expect(failed.contains("Another app uses the port of Vetro."), "\(failed)")
        #expect(failed.lacks("Point the camera"), "\(failed)")

        host.lastError = nil
        host.sharing.devices = .keyMissing
        let missing = try visibleText(
            of: SetupScanPage(controller: host),
            size: HostSetupView.size,
            expecting: [HostConnectStep.startAgain.title]
        )
        #expect(missing.contains(HostConnectStep.startAgain.title), "\(missing)")
    }

    @Test(
        "A link to a function marks its row, also when Tailscale is off [control:host-function-shown-row]",
        arguments: [
            HostFunction.viewOnly, .macName
        ]
    )
    func linkMarksItsRow(function: HostFunction) async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        let opened = OpenedRoute(route: HostSettingsRoute(function))
        #expect(opened.route.shown == function)
        let window = shownWindow(HostSettingsView(
            controller: host,
            lifecycleStore: makeTestLifecycleStore(),
            route: Binding(get: { opened.route }, set: { opened.route = $0 })
        ), size: NSSize(width: 880, height: 680))
        defer { window.orderOut(nil) }

        try await waitUntilMain { opened.route.shown == nil }
    }

    @Test("Each page of the setup has at most one primary button [control:host-setup-one-primary]")
    func pagesHaveOnePrimaryButton() throws {
        let pages = try HostSources.load(from: "HostMac/UI/Setup").files
        #expect(pages.count > 5)
        for (file, source) in pages {
            for page in source.split(separator: "SetupStage(").dropFirst() {
                let parts = page.split(separator: "} primary: {", maxSplits: 1)
                #expect(parts.count == 2, "\(file)")
                let end = parts.last?.range(of: "\n        }\n")?.lowerBound
                let primary = parts.last.map { $0[..<(end ?? $0.endIndex)] } ?? ""
                #expect(!parts[0].contains(".kit(.prominent)"), "\(file)")
                #expect(primary.ranges(of: ".kit(.prominent)").count <= 1, "\(file)")
            }
        }
    }

    private func shownWindow(_ view: some View, size: NSSize = HostSetupView.size) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        return window
    }
}

@Observable
@MainActor
private final class OpenedRoute {
    var route: HostSettingsRoute

    init(route: HostSettingsRoute) {
        self.route = route
    }
}
