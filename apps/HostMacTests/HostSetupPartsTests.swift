import AppKit
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroHost

@Suite("Parts of the host setup")
@MainActor
struct HostSetupPartsTests {
    @Test("Only a manual ticket gives a link, and its end clears the clipboard [control:host-pairing-link]")
    func linkBelongsToTheManualTicket() async throws {
        let board = NSPasteboard(name: NSPasteboard.Name("vetro-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.pairingLinkClipboard = PairingLinkClipboard(pasteboard: board, keeper: nil)
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }

        try await host.beginPairing(mode: .qrCode)
        host.copyPairingLink()
        #expect(host.manualPairingLink == nil)
        #expect(board.string(forType: .string) == nil)

        let manual = try await host.beginPairing(mode: .manualDetails)
        host.copyPairingLink()
        #expect(board.string(forType: .string) == manual.qrURI)
        #expect(board.types?.contains(PairingLinkClipboard.concealedType) == true)
        host.markPairingOfferUsed(manual.ticket.offerID)
        #expect(board.string(forType: .string) == nil)

        let next = try await host.beginPairing(mode: .manualDetails)
        host.copyPairingLink()
        #expect(board.string(forType: .string) == next.qrURI)
        host.dismissPairingOffer()
        #expect(board.string(forType: .string) == nil)

        try await host.beginPairing(mode: .manualDetails)
        host.copyPairingLink()
        board.clearContents()
        board.setString("My own text", forType: .string)
        host.dismissPairingOffer()
        #expect(board.string(forType: .string) == "My own text")
    }

    @Test("A refusal shows only after the time for an answer, and an answer ends it [control:host-local-network]")
    func refusalWaitsForTheAnswer() {
        #expect(HostLocalNetwork.unknown.after(.denied) == .waiting)
        #expect(HostLocalNetwork.waiting.permission == .unchecked)
        #expect(HostLocalNetwork.waiting.after(.denied) == .waiting)
        #expect(HostLocalNetwork.waiting.afterAnswerTime() == .refused)
        #expect(HostLocalNetwork.registered.afterAnswerTime() == .registered)
        #expect(HostLocalNetwork.refused.after(.denied) == .refused)
        #expect(HostLocalNetwork.refused.permission == .notAllowed)
        for state in [HostLocalNetwork.unknown, .waiting, .registered, .refused] {
            #expect(state.after(.registered) == .registered)
        }
    }

    @Test("Only news of the present listener counts, also when it comes early [control:host-local-network-news]")
    func onlyNewsOfThePresentListenerCounts() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        host.noteLocalNetwork(.registered, epoch: host.hostingEpoch)
        #expect(host.sharing.localNetwork == .registered)
        try await host.startHosting(port: 0)
        let epoch = host.hostingEpoch
        host.noteLocalNetwork(.registered, epoch: epoch)
        #expect(host.permissionStateWord(.localNetwork) == "Allowed")
        await host.stopHosting()
        #expect(host.sharing.localNetwork == .unknown)
        host.noteLocalNetwork(.denied, epoch: epoch)
        #expect(host.sharing.localNetwork == .unknown)
    }

    @Test("The helper knows each job by its words, and unknown words keep the watch [control:host-keeper-jobs]")
    func helperReadsItsJob() {
        let app = URL(filePath: "/Applications/VetroHost.app", directoryHint: .isDirectory)
        let copy = HostKeeperJob.clearCopy(HostOwnCopy(board: "A board", change: 7), afterSeconds: 120)
        for job in [HostKeeperJob.watch, .readScreenAccess, .reopen(bundle: app, after: 4242), copy] {
            #expect(HostKeeperJob(arguments: ["VetroKeeper"] + job.arguments) == job)
        }
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "reopen"]) == .watch)
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "reopen", "/Applications/VetroHost.app", "1"]) == .watch)
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "reopen", "/Applications/VetroHost.app", "x"]) == .watch)
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "screen-access", "more"]) == .watch)
        #expect(HostKeeperJob(arguments: []) == .watch)
    }

    @Test("The helper opens Vetro only after its own restart, and never a second copy [control:host-keeper-reopen]")
    func reopenWaitsForItsOwnApp() {
        #expect(hostReopenAnswer(isOldAppGone: false, isLockHeld: true, isLate: false) == .wait)
        #expect(hostReopenAnswer(isOldAppGone: false, isLockHeld: true, isLate: true) == .leave)
        #expect(hostReopenAnswer(isOldAppGone: true, isLockHeld: true, isLate: false) == .wait)
        #expect(hostReopenAnswer(isOldAppGone: true, isLockHeld: true, isLate: true) == .leave)
        #expect(hostReopenAnswer(isOldAppGone: true, isLockHeld: false, isLate: false) == .open)
        #expect(hostReopenAnswer(isOldAppGone: false, isLockHeld: false, isLate: false) == .wait)
    }

    @Test("The helper reads the screen permission, asks nothing and ends at once [control:host-keeper-screen]")
    func helperReadsThePermission() async throws {
        let keeper = try #require(SystemLaunchAtStartupManager.keeperBundle?.executableURL)
        let start = ContinuousClock.now
        let status = await HostKeeperCall(executableURL: keeper).status(of: .readScreenAccess)
        #expect(status == EXIT_SUCCESS || status == EXIT_FAILURE)
        #expect(ContinuousClock.now - start < .seconds(3))
        let missing = URL(filePath: "/nonexistent/VetroKeeper")
        #expect(await HostKeeperCall(executableURL: missing).status(of: .readScreenAccess) == nil)
        let source = try #require(HostSources.load(from: "HostKeeper").files["main.swift"])
        #expect(source.contains("exit(CGPreflightScreenCaptureAccess() ? EXIT_SUCCESS : EXIT_FAILURE)"))
        #expect(!source.contains("CGRequestScreenCaptureAccess"))
    }

    @Test("A move opens only a copy with the own signature, also one that the person made [control:host-app-mover]")
    func moveOpensOnlyAnOwnCopy() async {
        let app = URL(filePath: "/Applications/VetroHost.app", directoryHint: .isDirectory)
        struct Row {
            let move: HostAppMove
            let isOwn: Bool
            let canCopy: Bool
            let steps: [String]
        }
        let rows = [
            Row(move: .openInstalled(app), isOwn: true, canCopy: false, steps: ["open"]),
            Row(move: .openInstalled(app), isOwn: false, canCopy: true, steps: []),
            Row(move: .copy(to: app), isOwn: false, canCopy: true, steps: ["copy", "open"]),
            Row(move: .copy(to: app), isOwn: false, canCopy: false, steps: ["copy"]),
            Row(move: .copy(to: app), isOwn: true, canCopy: false, steps: ["open"])
        ]
        for row in rows {
            var steps: [String] = []
            let mover = HostAppMover(
                isOwn: { $0 == app && row.isOwn },
                copy: { _ in
                    steps.append("copy")
                    return row.canCopy
                },
                open: { opened in
                    steps.append(opened == app ? "open" : "other")
                    return true
                }
            )
            #expect(await mover.perform(row.move) == (row.steps.last == "open"), "\(row)")
            #expect(steps == row.steps, "\(row)")
        }
    }

    @Test("A copy with a wrong signature stays nowhere, and a good one loses the download mark [control:host-app-copy]")
    func copyNeedsItsSignature() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "Downloads/VetroHost.app", directoryHint: .isDirectory)
        let file = app.appending(path: "Contents/Info.plist")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: file)
        let mark = Data("0081;0;Browser;".utf8)
        for item in [app, file] {
            let result = mark.withUnsafeBytes {
                setxattr(item.path(percentEncoded: false), "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
            }
            try #require(result == 0)
        }
        let target = folder.appending(path: "Applications/VetroHost.app", directoryHint: .isDirectory)
        func entries() -> [String] {
            let path = target.deletingLastPathComponent().path(percentEncoded: false)
            return (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        }

        #expect(!HostAppCopy.make(of: app, at: target) { $0 == app })
        #expect(entries().isEmpty)

        #expect(HostAppCopy.make(of: app, at: target) { _ in true })
        #expect(entries() == ["VetroHost.app"])
        for item in [target, target.appending(path: "Contents/Info.plist")] {
            #expect(getxattr(item.path(percentEncoded: false), "com.apple.quarantine", nil, 0, 0, 0) == -1)
        }
        #expect(getxattr(file.path(percentEncoded: false), "com.apple.quarantine", nil, 0, 0, 0) == mark.count)
        #expect(!HostAppCopy.make(of: app, at: target) { _ in true })
    }

    @Test("Only an app with the signature of this app counts as an own copy [control:host-app-own]")
    func onlyTheOwnSignatureCounts() async {
        #expect(await HostAppCopy.isOwn(Bundle.main.bundleURL))
        #expect(await !HostAppCopy.isOwn(URL(filePath: "/System/Applications/Calculator.app")))
        #expect(await !HostAppCopy.isOwn(URL(filePath: "/nonexistent/VetroHost.app")))
    }

    @Test("Tailscale that stays on the way gives no green line after 20 seconds [control:host-tailscale-stalled]")
    func stalledTailscaleIsNotGreen() async throws {
        let clock = HostManualClock()
        let settings = makePrivateHostTailnetSettings()
        settings.setHasStoredSignIn(true)
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: settings,
            sharingSettings: .inMemory(wish: .on),
            remoteSetupClock: clock
        )
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        host.applyTailnetNodeState(.starting)
        #expect(host.tailscaleReach == .none)
        await clock.waitForSleeps(1)
        clock.advance(by: HostSessionController.tailscaleStartTime)
        try await waitUntilMain { host.tailscaleReach == .noAnswer }
        #expect(host.needsOwnerInTheMenuBar)

        try host.applyTailnetNodeState(.running(makeTailnetSelf()))
        #expect(!host.remoteSetup.hasStalled)
        host.applyTailnetNodeState(.failed(.stateUnreadable))
        #expect(host.tailscaleReach == .unreadable)
        host.applyTailnetNodeState(.failed(.library(code: 7)))
        #expect(host.tailscaleReach == .stopped)
    }

    @Test(
        "A sign-in that the owner stopped shows no green line and blames no network [control:host-tailscale-cancelled]"
    )
    func cancelledTailscaleSaysThatItStopped() async throws {
        let page = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let clock = HostManualClock()
        let settings = makePrivateHostTailnetSettings()
        settings.setHasStoredSignIn(true)
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: settings,
            sharingSettings: .inMemory(wish: .on),
            remoteSetupClock: clock
        )
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        host.applyTailnetNodeState(.awaitingLogin(page, reason: .keyExpired))
        #expect(host.tailscaleReach == .ended)

        await host.performRemoteSetupAction(.cancel)
        host.applyTailnetNodeState(.stopped)

        #expect(host.tailscaleReach == .stopped)
        #expect(host.needsOwnerInTheMenuBar)
        #expect(host.tailscaleWaitTask == nil)
    }

    @Test("Only a saved protection ends the warning of a tunnel, not a typed one [control:host-tunnel-warning]")
    func typedValuesDoNotProtectATunnel() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        host.cloudflareState.activeRoute = .cloudflareNamedTunnel(hostname: "mac.example.com")
        #expect(host.cloudflareState.hasUnprotectedTunnel)
        host.cloudflareState.accessTeamDomain = "team.cloudflareaccess.com"
        host.cloudflareState.accessAudience = "aud"
        #expect(host.cloudflareState.hasUnprotectedTunnel)
        host.cloudflareState.isAccessApplied = true
        #expect(!host.cloudflareState.hasUnprotectedTunnel)
        await host.stopCloudflareTunnel()
        #expect(!host.cloudflareState.isAccessApplied)
    }

    @Test(
        "Done saves each answer about the start, and a refusal keeps the page one time [control:host-setup-login-item]"
    )
    func doneSavesTheStartWithTheMac() async {
        for isWanted in [true, false] {
            let host = makeRemoteSetupHost(hostTailnet: nil)
            let item = InertLaunchAtStartupManager(status: isWanted ? .disabled : .enabled)
            host.sharing.setup.startsAtSignIn = isWanted
            await host.finishSetup(with: makeTestLifecycleStore(startsWithMac: item))
            #expect(item.status.isEnabled == isWanted)
            #expect(!host.sharing.setup.isOpen)
        }
        let host = makeRemoteSetupHost(hostTailnet: nil)
        #expect(host.sharing.setup.startsAtSignIn)
        let store = makeTestLifecycleStore(startsWithMac: RefusingStartupManager())
        await host.finishSetup(with: store)
        #expect(host.sharing.setup.isOpen)
        #expect(host.sharing.setup.isLoginItemRefused)
        await host.finishSetup(with: store)
        #expect(!host.sharing.setup.isOpen)
    }

    @Test("After a refusal and a yes, Done still follows the switch [control:host-setup-login-off]")
    func doneFollowsTheSwitchAfterARefusal() async {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        await host.finishSetup(with: makeTestLifecycleStore(startsWithMac: RefusingStartupManager()))
        #expect(host.sharing.setup.isLoginItemRefused)

        let item = InertLaunchAtStartupManager(status: .enabled)
        host.sharing.setup.startsAtSignIn = false
        await host.finishSetup(with: makeTestLifecycleStore(startsWithMac: item))

        #expect(!item.status.isEnabled)
        #expect(!host.sharing.setup.isOpen)
    }

    @Test("Each state of Tailscale gives one line and one button in the setup [control:host-setup-tailscale]")
    func tailscaleStagesAreTotal() throws {
        let page = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let stages: [(TailnetNodeState, TailscaleSignInStage)] = try [
            (.stopped, .signedOut),
            (.signedOut(.notSignedIn), .signedOut),
            (.signedOut(.keyExpired), .expired),
            (.starting, .working("Contacting Tailscale…")),
            (.awaitingLogin(page, reason: .notSignedIn), .working("Finish in your browser.")),
            (.awaitingApproval, .waitsForTheOwner),
            (.running(makeTailnetSelf()), .ready)
        ]
        for (state, stage) in stages {
            #expect(tailscaleSignInStage(for: state, openedSignInURL: page) == stage, "\(state)")
        }
        #expect(tailscaleSignInStage(
            for: .awaitingLogin(page, reason: .notSignedIn),
            openedSignInURL: nil
        ) == .signedOut)
        #expect(RemoteSetupAction.signIn.title == "Sign In to Tailscale")
    }

    @Test("Two open pages keep the sign-in, and only the last close ends it [control:host-remote-pages]")
    func lastPageEndsTheSignInWork() async {
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .on))
        host.sharing.isManaged = true
        await host.remoteSetupDidOpen()
        await host.remoteSetupDidOpen()
        await host.remoteSetupDidClose()
        #expect(host.sharing.setupWork.contains(.remoteAccess))
        await host.remoteSetupDidClose()
        #expect(!host.sharing.setupWork.contains(.remoteAccess))
        await host.stopHosting()
    }

    @Test("A code names only a way that works for a new phone [control:host-pair-reach]")
    func reachLineIsTrueForANewPhone() throws {
        let home = TransportRoute.localNetwork(host: "192.168.1.42", port: 47800)
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        #expect(pairingReachLine(for: [home]) == "Keep your phone on the same Wi-Fi as this Mac.")
        #expect(pairingReachLine(for: [home, tailnet])
            .hasSuffix("After you sign in on your phone, it also works away."))
    }
}

extension HostSetupPartsTests {
    @Test("An old pairing link goes also when Vetro is gone, and nothing else goes [control:host-pairing-link-end]")
    func helperClearsAnOldLink() async throws {
        let keeper = try #require(SystemLaunchAtStartupManager.keeperBundle?.executableURL)
        let board = NSPasteboard(name: NSPasteboard.Name("vetro-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }

        PairingLinkClipboard(pasteboard: board, keeper: keeper).copy("vetro://pair", forSeconds: 1)
        let copied = board.changeCount
        #expect(board.string(forType: .string) == "vetro://pair")
        try await waitUntilMain { board.changeCount != copied }
        #expect(board.string(forType: .string) == nil)

        board.clearContents()
        board.setString("My own text", forType: .string)
        let earlier = HostOwnCopy(board: board.name.rawValue, change: copied)
        let helper = HostKeeperCall(executableURL: keeper)
        #expect(await helper.status(of: .clearCopy(earlier, afterSeconds: 0)) == EXIT_SUCCESS)
        #expect(board.string(forType: .string) == "My own text")
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "clear-copy", "A board", "7", "601"]) == .watch)
        #expect(HostKeeperJob(arguments: ["VetroKeeper", "clear-copy", "A board", "x", "120"]) == .watch)
    }

    @Test("Only a yes or a no of the helper counts as an answer [control:host-keeper-screen-answer]")
    func helperThatFailsGivesNoAnswer() async {
        let answers: [(String, Bool?)] = [("/usr/bin/true", true), ("/usr/bin/false", false), ("/nonexistent", nil)]
        for (path, answer) in answers {
            #expect(await HostKeeperCall(executableURL: URL(filePath: path)).screenAccess() == answer)
        }
    }

    @Test("A ticket that ended gives no link, and the clipboard keeps its text [control:host-pairing-link-late]")
    func endedTicketGivesNoLink() async throws {
        let board = NSPasteboard(name: NSPasteboard.Name("vetro-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let clock = MutableTestClockBox()
        let host = makeRemoteSetupHost(hostTailnet: nil, clock: { clock.now() })
        host.pairingLinkClipboard = PairingLinkClipboard(pasteboard: board, keeper: nil)
        try await host.startHosting(port: 0)
        defer { Task { await host.stopHosting() } }
        let offer = try await host.beginPairing(mode: .manualDetails)
        #expect(host.copyPairingLink())
        #expect(board.string(forType: .string) == offer.qrURI)

        board.clearContents()
        board.setString("My own text", forType: .string)
        clock.stepWallClock(by: PairingTicket.defaultTTLSeconds)
        #expect(!host.copyPairingLink())
        #expect(board.string(forType: .string) == "My own text")
        let page = try #require(HostSources.load(from: "HostMac/UI").files["PairingCode.swift"])
        #expect(page.contains("hasCopied = controller.copyPairingLink()"))
    }

    @Test("An installed app with another signature never stops the move [control:host-app-foreign]")
    func foreignCopyNeverStopsTheMove() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-place-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let folders = HostAppFolders(
            shared: folder.appending(path: "Applications", directoryHint: .isDirectory),
            own: folder.appending(path: "Home/Applications", directoryHint: .isDirectory)
        )
        let name = Bundle.main.bundleURL.lastPathComponent
        func install(_ name: String) throws {
            let contents = folders.shared.appending(path: "\(name)/Contents", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let identifier = try #require(Bundle.main.bundleIdentifier)
            try PropertyListSerialization
                .data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
        }

        try install(#require(HostAppFolders.appNames.first { $0 != name }))
        #expect(HostSetupServices.place(of: .main, in: folders)
            == .elsewhere(.copy(to: folders.shared.appending(path: name, directoryHint: .isDirectory))))

        try install(name)
        #expect(HostSetupServices.place(of: .main, in: folders)
            == .elsewhere(.copy(to: folders.own.appending(path: name, directoryHint: .isDirectory))))
    }

    @Test("An installed copy with a lost file never stops the move [control:host-app-damaged]")
    func damagedCopyNeverStopsTheMove() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "vetro-place-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        let folders = HostAppFolders(
            shared: folder.appending(path: "Applications", directoryHint: .isDirectory),
            own: folder.appending(path: "Home/Applications", directoryHint: .isDirectory)
        )
        let app = Bundle.main.bundleURL
        let otherName = try #require(HostAppFolders.appNames.first { $0 != app.lastPathComponent })
        let installed = folders.shared.appending(path: otherName, directoryHint: .isDirectory)
        try files.createDirectory(at: folders.shared, withIntermediateDirectories: true)
        try files.copyItem(at: app, to: installed)
        #expect(HostSetupServices.place(of: .main, in: folders) == .elsewhere(.openInstalled(installed)))

        let resources = installed.appending(path: "Contents/Resources", directoryHint: .isDirectory)
        let sealed = try files.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)
        try files.removeItem(at: #require(sealed.first { $0.pathExtension != "lproj" }))
        let free = folders.shared.appending(path: app.lastPathComponent, directoryHint: .isDirectory)
        #expect(HostSetupServices.place(of: .main, in: folders) == .elsewhere(.copy(to: free)))
    }
}

@MainActor
private final class RefusingStartupManager: HostLaunchAtStartupManaging {
    let status = HostLaunchAtStartupStatus.disabled

    func setEnabled(_: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        throw .registrationFailed("no permission")
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        status
    }
}
